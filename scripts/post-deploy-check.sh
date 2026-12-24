#!/usr/bin/env bash
# post-deploy-check.sh <machine> [host] — what to look at after `clan machines update`.
#
# Usage:
#   ./scripts/post-deploy-check.sh ernst
#   ./scripts/post-deploy-check.sh jens 10.0.10.173   # override the address
#
# The host defaults to the machine's own clan targetHost — the address
# `clan machines update` deployed to. It used to default to ernst's IP for
# EVERY machine, so `post-deploy-check.sh jens` compared jens' wanted
# generation with ernst's running one and reported a DRIFT that was not
# there (2026-12-02). The hostname check below catches any such mix-up.
#
# ── WHY THIS EXISTS AS A SCRIPT ─────────────────────────────────────────────
#
# The repo's own rule is one deploy per ROUND of findings, not one per finding
# (M32 cost six). That only works if the whole round is gathered in one pass,
# and a checklist in a document does not get followed the same way twice.
#
# Every check here answers a question that a green `systemctl status` does not:
#
#   - the host's `systemctl --failed` is clean whether or not a unit INSIDE a
#     container died, so each container is asked separately;
#   - `--collect` on the probe is required, or the probe unit itself lingers
#     and fires a false ContainerSystemdUnitFailed alert (four of those on
#     2026-09-27);
#   - a container with no VLAN tag is simply unreachable while every
#     indicator says healthy, so the bridge ports are counted;
#   - and the running generation is compared against the wanted one, because
#     a deploy that silently shipped stale code looks exactly like a deploy
#     that worked.
set -uo pipefail

m="${1:?usage: post-deploy-check.sh <machine>}"
# Refuse a name that is not a machine BEFORE doing anything with it.  An
# argument copied with a trailing dot ("ernst.") evaluated
# `nixosConfigurations.ernst..config…` and surfaced only as an empty `want`
# in the generation check (2026-11-18).
if [ ! -d "$(dirname "$0")/../machines/$m" ]; then
  echo "post-deploy-check: '$m' is not a machine; known: $(ls "$(dirname "$0")/../machines" | tr '\n' ' ')" >&2
  exit 2
fi
repo=$(cd "$(dirname "$0")/.." && pwd)
if [ -n "${2:-}" ]; then
  host="$2"
else
  # A single attribute, a few seconds: not the minute the toplevel takes.
  host=$(nix eval --no-update-lock-file --raw \
    "${repo}#nixosConfigurations.${m}.config.clan.core.networking.targetHost" 2>/dev/null)
  host="${host#*@}" # root@ is added at every ssh call below
  if [ -z "$host" ]; then
    echo "post-deploy-check: no clan targetHost for '$m'; pass the address: post-deploy-check.sh $m <host>" >&2
    exit 2
  fi
fi
fail=0

say() { printf '\n── %s\n' "$1"; }
bad() { printf '   !! %s\n' "$1"; fail=1; }
ok()  { printf '   ok %s\n' "$1"; }

# ── REACHABILITY FIRST, AND SAY WHY IF NOT ─────────────────────────────────
#
# Every section below is an ssh round trip. Without this preflight, an
# unreachable host means six sections that each hang for their own timeout and
# then report "could not read" without saying what went wrong — which is how
# this script's first run spent a minute telling me nothing useful.
#
# The failure worth naming is the YubiKey one: a key the agent lists and a card
# gpg can read will still refuse to SIGN when pinentry cannot prompt, and the
# message for that is `agent refused operation`, not anything about the host.
say "reachability"
# `timeout` around the whole call, not just ConnectTimeout: the TCP connect
# succeeds and then AUTH hangs — a YubiKey that cannot sign takes about a
# minute to give up, which ConnectTimeout does not bound at all.
sshout=$(timeout 20 ssh -o ConnectTimeout=8 -o BatchMode=yes -o NumberOfPasswordPrompts=0 "root@${host}" true 2>&1)
rc=$?
hung=0
if [ "$rc" -eq 124 ]; then
  hung=1
  sshout="${sshout}${sshout:+ }timed out after 20s — auth hung, same symptom"
fi
if [ -n "$sshout" ]; then
  bad "cannot ssh to root@${host}:"
  printf '%s\n' "$sshout" | sed 's/^/      /'
  # The hint fires on the explicit message AND on a hang, because a YubiKey
  # that cannot sign usually hangs first and only sometimes gets as far as
  # printing `agent refused operation`.
  case "$sshout$hung" in
    *"agent refused operation"*|*1)
      cat >&2 <<'HINT'

   The YubiKey is not signing. The card itself is usually fine — check with
   `gpg --card-status`, which needs no PIN. If that works, it is the pinentry
   path, and the fix is from a terminal with a TTY:

       export GPG_TTY=$(tty)
       gpgconf --kill gpg-agent && gpg --card-status    # touch/PIN when asked
       ssh root@HOST true

   If `gpg --card-status` ALSO fails, it is the other failure: something else
   holds the CCID interface (yubioath-flutter is the usual culprit). Check
   `journalctl -u pcscd -n 20` for LIBUSB_ERROR_BUSY.
HINT
      ;;
  esac
  echo
  echo "post-deploy-check: host unreachable; nothing else was checked." >&2
  exit 1
fi
ok "ssh works (root@${host})"

# The wrong host passes every other section: wrong-but-healthy looks the same
# as right. Refuse before comparing anything.
rhost=$(ssh -o ConnectTimeout=8 "root@${host}" hostname 2>/dev/null)
if [ "$rhost" != "$m" ]; then
  bad "root@${host} is '${rhost}', not '${m}' — wrong address for this machine"
  echo "post-deploy-check: refusing to compare ${m} against another host." >&2
  exit 1
fi

say "generation: wanted vs running"
# The flake is the repo this script lives in, not the caller's working
# directory: `.#` from anywhere else evaluates nothing and reads as an empty
# `want`.  The evaluation's stderr is kept and shown on failure — swallowing
# it left `want=''` with no reason at all, twice (2026-11-17 and -18).
# ($repo is set at the top, where the host is looked up.)
# Evaluating a whole machine is ~60 s (measured on the laptop, 2026-11-18)
# while every other section here takes seconds — without this line the
# script looks hung.
echo "   … evaluating ${m} from ${repo} (about a minute)"
evalerr=$(mktemp)
trap 'rm -f "$evalerr"' EXIT
want=$(nix eval --no-update-lock-file --raw \
  "${repo}#nixosConfigurations.${m}.config.system.build.toplevel" 2>"$evalerr")
have=$(ssh -o ConnectTimeout=8 "root@${host}" readlink /run/current-system 2>/dev/null)
if [ -z "$want" ] || [ -z "$have" ]; then
  bad "could not read one of the two paths (want='$want' have='$have')"
  if [ -z "$want" ]; then
    echo "      nix eval said (warnings left out):"
    grep -v -E '^evaluation warning:|^[[:space:]]|^$' "$evalerr" | tail -8 | sed 's/^/        /'
  fi
elif [ "$want" = "$have" ]; then
  ok "$(basename "$have")"
else
  bad "DRIFT — the deploy did not land what this tree evaluates to"
  printf '      want %s\n      have %s\n' "$want" "$have"
fi

say "what the deploy changed"
# Informational, never a finding. The previous system is the generation
# before the newest switch INTO the running one, so a redeploy of an
# unchanged tree still diffs against what ran before it.  A kernel, initrd
# or module change only takes effect at the next boot, which is otherwise
# easy to forget after a green switch.
ssh -o ConnectTimeout=10 "root@${host}" bash -s <<'REMOTE' 2>/dev/null || bad "could not read the system profile"
cur=$(readlink -f /run/current-system)
prev=; last=
for l in $(ls -1vd /nix/var/nix/profiles/system-*-link 2>/dev/null); do
  p=$(readlink -f "$l")
  if [ "$p" = "$cur" ] && [ "$last" != "$cur" ]; then prev=$last; fi
  last=$p
done
if [ -z "$prev" ]; then
  echo "   .. no earlier generation to compare with"
else
  echo "   .. $(basename "$prev")"
  echo "   -> $(basename "$cur")"
  diff=$(nix --extra-experimental-features nix-command store diff-closures "$prev" "$cur" 2>&1)
  n=$(printf '%s\n' "$diff" | grep -c .)
  if [ "$n" -eq 0 ]; then
    echo "   no package changes"
  else
    printf '%s\n' "$diff" | head -40 | sed 's/^/      /'
    [ "$n" -gt 40 ] && echo "      … $((n - 40)) more lines (nix store diff-closures $prev $cur)"
  fi
fi
for f in kernel initrd kernel-modules; do
  if [ "$(readlink -f /run/booted-system/$f)" != "$(readlink -f /run/current-system/$f)" ]; then
    echo "   .. $f differs from the booted system: takes effect at the next reboot"
  fi
done
REMOTE

say "host units"
hf=$(ssh -o ConnectTimeout=8 "root@${host}" 'systemctl --failed --no-legend' 2>/dev/null)
if [ -z "$hf" ]; then ok "none failed"; else bad "failed on the host:"; printf '%s\n' "$hf"; fi

# Prints what a remote section printed, and counts each `!!` line in it as a
# finding. The remote loops below print their own `!!`, which used to reach
# the screen without setting $fail, so the script ended "nothing to report"
# under a finding.
remote() {
  local out rc
  out=$(cat)
  rc=$1
  [ -n "$out" ] && printf '%s\n' "$out"
  case "$out" in *'   !! '*) fail=1 ;; esac
  return "$rc"
}

say "units inside every container"
# `--collect` is not optional: without it the probe unit lingers as a failed
# unit and alerts on itself.
out=$(ssh -o ConnectTimeout=20 "root@${host}" '
  for c in $(machinectl list --no-legend | awk "{print \$1}"); do
    out=$(systemd-run --machine="$c" --collect --pipe --quiet \
            systemctl --failed --no-legend 2>&1)
    if [ -n "$out" ]; then printf "   !! %s:\n%s\n" "$c" "$out"; else printf "   ok %s\n" "$c"; fi
  done' 2>/dev/null)
remote $? <<<"$out" || bad "could not enumerate containers"

say "restart loops, on the host and in every container"
# A unit that crashes and is restarted (Restart=on-failure/always) is never
# "failed": it sits in `activating (auto-restart)` between attempts, so the
# two sections above stay clean. That is how #739 took all three mneme
# units down for an evening while this script said "nothing to report"
# (2026-12-24, ModuleNotFoundError every 5 s, 1728 crashes each).
#
# Every crash, though, leaves systemd's "unit failed" journal record
# (MESSAGE_ID d9b373ed…, with UNIT=). Counted from the moment the running
# generation was switched in, three or more for one unit is a loop. A unit
# that EXITS CLEANLY and is restarted by Restart=always (the iroh dumbpipe
# does that about once a minute) writes no such record and is not counted.
# Units in auto-restart at this moment are reported too, for a check run so
# soon after the switch that a fresh loop has not failed three times yet.
out=$(ssh -o ConnectTimeout=20 "root@${host}" bash -s 2>/dev/null <<'REMOTE'
scan=$(cat <<'SCAN'
since=$1 where=$2
PATH=/run/current-system/sw/bin:$PATH  # systemd-run --machine starts with none
journalctl --since "@$since" MESSAGE_ID=d9b373ed55a64feb8242e02dbe79a49c \
    -o export --no-pager 2>/dev/null | sed -n 's/^UNIT=//p' |
  grep -v '^run-' | sort | uniq -c |  # run-*: ad-hoc systemd-run, this probe's own included
  while read -r n u; do
    if [ "$n" -ge 3 ]; then
      printf '   !! %s%s failed %s times since the deploy\n' "$where" "$u" "$n"
    else
      printf '   .. %s%s failed %s time(s) since the deploy\n' "$where" "$u" "$n"
    fi
  done
for u in $(systemctl list-units --all --no-legend --plain --state=auto-restart | awk '{print $1}'); do
  printf '   !! %s%s is waiting to be restarted (auto-restart)\n' "$where" "$u"
done
SCAN
)
# The generation's switch time: the symlink is replaced at every switch.
since=$(stat -c %Y /run/current-system)
sh -c "$scan" sh "$since" ''
for c in $(machinectl list --no-legend | awk '{print $1}'); do
  printf '%s\n' "$scan" |
    systemd-run --machine="$c" --collect --pipe --quiet /bin/sh -s "$since" "$c: " 2>&1
done
REMOTE
)
rc=$?
remote "$rc" <<<"$out" || bad "could not scan for restart loops"
case "$out" in *'   !! '*) ;; *) [ "$rc" -eq 0 ] && ok "no unit keeps crashing" ;; esac

say "podman containers"
out=$(ssh -o ConnectTimeout=10 "root@${host}" '
  for u in $(systemctl list-units --no-legend "podman-*.service" | awk "{print \$1}"); do
    s=$(systemctl is-active "$u" 2>/dev/null)
    if [ "$s" = active ]; then printf "   ok %s\n" "$u"; else printf "   !! %s is %s\n" "$u" "$s"; fi
  done' 2>/dev/null)
remote $? <<<"$out" || bad "could not enumerate podman units"

say "bridge VLAN tags"
# A vb-* port with no tag is a container that is up and unreachable. br0 has
# DefaultPVID = "none", so a miss is fail-closed and silent.
tagged=$(ssh -o ConnectTimeout=8 "root@${host}" "bridge vlan show | grep -c ' 90 '" 2>/dev/null)
ports=$(ssh -o ConnectTimeout=8 "root@${host}" "bridge vlan show | grep -c '^vb-'" 2>/dev/null)
printf '   %s ports tagged 90, %s vb-* ports present\n' "${tagged:-?}" "${ports:-?}"
[ "${tagged:-0}" -ge "${ports:-1}" ] || bad "fewer tags than ports — check 'bridge vlan show'"

say "the dirs units that guard a dataset"
# These REFUSE rather than create when a mount is wrong, so an inactive one is
# a service whose state would have landed on a filesystem that rolls back.
out=$(ssh -o ConnectTimeout=10 "root@${host}" '
  for u in $(systemctl list-units --no-legend "*-dirs.service" | awk "{print \$1}"); do
    s=$(systemctl show -p Result --value "$u" 2>/dev/null)
    if [ "$s" = success ]; then printf "   ok %s\n" "$u"; else printf "   !! %s result=%s\n" "$u" "$s"; fi
  done' 2>/dev/null)
remote $? <<<"$out" || bad "could not enumerate dirs units"

printf '\n'
if [ "$fail" -eq 0 ]; then
  echo "post-deploy-check: nothing to report."
else
  echo "post-deploy-check: findings above. Batch them into ONE fix PR —" >&2
  echo "  the repo's rule is one deploy per round, not one per finding." >&2
  exit 1
fi
