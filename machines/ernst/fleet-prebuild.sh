# Body of `clanarchy-fleet-prebuild` (machines/ernst/fleet-prebuild.nix sets
# REPO, STATE, NTFY_SPLIT, NTFY_URL_FILE, NTFY_TOKEN_FILE, MAX_JOBS).
#
# For main and for the newest chore/flake-update-* branch: when the commit is
# one this has not tried yet, build every machine's toplevel and keep it as a
# GC root, so Harmonia serves it and a deploy is a download; then run every
# `vm-*` check (VM tests, need kvm). One ntfy message
# per update branch, pass or fail (that is the merge signal); main reports
# only failures.
#
#   clanarchy-fleet-prebuild            what the timer runs
#   clanarchy-fleet-prebuild --force    rebuild even an already-tried commit
#   clanarchy-fleet-prebuild --only M   build machine M only (implies --force)
#   clanarchy-fleet-prebuild status     the last result per ref

log() { echo "fleet-prebuild: $*"; }

notify() {
  local title=$1 msg=$2 tags=$3 split base topic
  [ -r "$NTFY_URL_FILE" ] || { log "(no ntfy var) $title: $msg"; return 0; }
  split=$("$NTFY_SPLIT" "$NTFY_URL_FILE" 2>/dev/null) || { log "(ntfy url unusable) $title: $msg"; return 0; }
  base=${split% *}
  topic=${split#* }
  local auth=()
  if [ -n "$NTFY_TOKEN_FILE" ] && [ -r "$NTFY_TOKEN_FILE" ]; then
    auth=(-H "Authorization: Bearer $(tr -d '[:space:]' < "$NTFY_TOKEN_FILE")")
  fi
  curl -fsS -m 15 --retry 3 --retry-all-errors --retry-delay 5 "${auth[@]}" -H "Title: $title" -H "Tags: $tags" \
    --data-binary "$msg" "$base/$topic" > /dev/null || log "ntfy publish failed"
}

# The last lines naming an error, unindented. Nix nests its message in
# indented continuation lines, so a filter on column-0 `error:` keeps only
# the bare word; warnings never contain `error`.
excerpt() { grep -E 'error|failed' "$1" | sed 's/^[[:space:]]*//' | tail -n 4; }

# A ref name as a file name: chore/flake-update-2026-12-07 → chore_flake-update-2026-12-07
slug() { tr '/' '_' <<<"$1"; }

if [ "${1:-}" = status ]; then
  for f in "$STATE"/result-*; do
    [ -e "$f" ] || { echo "no runs yet"; exit 0; }
    printf '%s: %s\n' "${f##*/result-}" "$(cat "$f")"
  done
  exit 0
fi
force=0 only=""
while [ $# -gt 0 ]; do
  case $1 in
    --force) force=1 ;;
    --only) only=${2:?--only needs a machine}; force=1; shift ;;
    *) echo "usage: clanarchy-fleet-prebuild [status | --force | --only <machine>]" >&2; exit 2 ;;
  esac
  shift
done

mkdir -p "$STATE/roots" "$STATE/logs"

# A failure to LIST is the one hard failure: the unit goes red, which
# `systemctl --failed` and post-deploy-check.sh show. A failed BUILD is a
# finding about the tree, reported over ntfy, and the unit stays green.
refs=$(git ls-remote "$REPO" refs/heads/main 'refs/heads/chore/flake-update-*') || {
  log "cannot list refs of $REPO"
  exit 1
}

main_sha=$(awk '$2 == "refs/heads/main" {print $1}' <<<"$refs")
# The branch name carries its date, so the newest sorts last.
upd_line=$(awk '$2 ~ /^refs\/heads\/chore\/flake-update-/' <<<"$refs" | sort -k2 | tail -n 1)

targets=()
[ -n "$main_sha" ] && targets+=("main $main_sha")
[ -n "$upd_line" ] && targets+=("${upd_line#*refs/heads/} ${upd_line%%[[:space:]]*}")

for t in "${targets[@]}"; do
  ref=${t% *}
  sha=${t#* }
  s=$(slug "$ref")
  if [ "$force" = 0 ] && [ "$(cat "$STATE/tried-$s" 2>/dev/null)" = "$sha" ]; then
    log "$ref @ ${sha:0:8}: already tried"
    continue
  fi
  # Written BEFORE building: a commit that fails is not retried every half
  # hour; a new push (or --force) is what tries again.
  echo "$sha" > "$STATE/tried-$s"

  flake="$REPO_FLAKE/$sha"
  log "$ref @ ${sha:0:8}: evaluating"
  if ! machines=$(nix eval --raw "$flake#nixosConfigurations" \
      --apply 'c: builtins.concatStringsSep " " (builtins.attrNames c)' 2>"$STATE/logs/$s-eval.log"); then
    msg="$ref @ ${sha:0:8}: the flake did not evaluate.
$(excerpt "$STATE/logs/$s-eval.log")"
    echo "FAIL ${sha:0:8} $(date -Is) flake eval" > "$STATE/result-$s"
    notify "Prebuild failed: $ref" "$msg" "x"
    continue
  fi

  if [ -n "$only" ]; then
    grep -qw -- "$only" <<<"$machines" || { log "no machine '$only' (have: $machines)"; exit 2; }
    machines=$only
  fi

  ok=() bad=()
  start=$(date +%s)
  for m in $machines; do
    log "$ref @ ${sha:0:8}: building $m"
    if nix build --keep-going --max-jobs "$MAX_JOBS" \
        --out-link "$STATE/roots/$s-$m" \
        "$flake#nixosConfigurations.$m.config.system.build.toplevel" \
        > "$STATE/logs/$s-$m.log" 2>&1; then
      ok+=("$m")
    else
      bad+=("$m")
      # Keep the previous root out of the way: a stale root under this name
      # would look like a successful prebuild of this commit.
      rm -f "$STATE/roots/$s-$m"
    fi
  done

  # The VM tests (checks named vm-*, see flake.nix): they need kvm, which
  # CI lacks and ernst has. A test is a derivation, so one whose inputs this
  # commit did not touch is already built and costs nothing. Skipped with
  # --only, which is about one machine.
  if [ -z "$only" ]; then
    checks=$(nix eval --raw "$flake#checks.x86_64-linux" --apply \
      'c: builtins.concatStringsSep " " (builtins.filter (n: builtins.substring 0 3 n == "vm-") (builtins.attrNames c))' \
      2>"$STATE/logs/$s-checks-eval.log") || checks=""
    for c in $checks; do
      log "$ref @ ${sha:0:8}: testing $c"
      if nix build --no-link --max-jobs "$MAX_JOBS" "$flake#checks.x86_64-linux.$c" \
          > "$STATE/logs/$s-$c.log" 2>&1; then
        ok+=("$c")
      else
        bad+=("$c")
      fi
    done
  fi
  mins=$(( ($(date +%s) - start) / 60 ))

  if [ ${#bad[@]} -eq 0 ]; then
    echo "OK ${sha:0:8} $(date -Is) ${ok[*]} (${mins} min)" > "$STATE/result-$s"
    log "$ref @ ${sha:0:8}: all built (${mins} min)"
    if [ "$ref" != main ]; then
      notify "Prebuild OK: $ref" "All ${#ok[@]} builds and VM tests passed in ${mins} min (${ok[*]}). The cache is warm: merge, then deploy." "white_check_mark"
    fi
  else
    detail=""
    for m in "${bad[@]}"; do
      detail+="
── $m:
$(excerpt "$STATE/logs/$s-$m.log")"
    done
    echo "FAIL ${sha:0:8} $(date -Is) ${bad[*]}" > "$STATE/result-$s"
    log "$ref @ ${sha:0:8}: FAILED on ${bad[*]}"
    notify "Prebuild failed: $ref" "$ref @ ${sha:0:8}: ${bad[*]} did not build (${ok[*]:-none} did). Logs: $STATE/logs/$s-<machine>.log on ernst.$detail" "x"
  fi
done
