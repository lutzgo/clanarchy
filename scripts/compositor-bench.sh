# compositor-bench — resource measurement for the compositor trial on jens
# (niri vs labwc vs Umbriel, plus Plasma Bigscreen). Packaged with its dependencies by
# modules/desktop/compositor-bench.nix; procedure in
# docs/guides/compositor-trial.md.
#
# RUN AS ROOT, while the target user is logged into the session to measure:
#
#     ssh root@jens compositor-bench [user] [repetitions] [seconds]
#
# Root because package energy (RAPL energy_uj) and other users'
# /proc/<pid>/smaps_rollup are root-only. The workloads run INSIDE the user's
# session, as transient units of their systemd user manager
# (`systemd-run --user -M user@`), which carries the session's WAYLAND_DISPLAY.
#
# Scenarios, each `seconds` long, `repetitions` times, 20 s settle between:
#   idle             only the desktop (bar, wallpaper) on screen
#   terminal-flood   foot printing a base64 stream — continuous damage
#   mpv-windowed     1080p30 H.264, hardware decode, composited
#   mpv-fullscreen   the same, fullscreen — the direct-scanout path
#
# Per scenario: CPU % and PSS per process group (compositor, shell, portals,
# xwayland, session manager = UWSM, helpers) and mean power per RAPL domain
# (package; on Intel also core and uncore/iGPU). Writes one JSON per run to
# ~user/.local/share/compositor-bench/<desktop>-<timestamp>.json, plus the Wayland global
# list (wayland-info) and portal interfaces for the feature matrix.

user="${1:-lgo}"
reps="${2:-3}"
secs="${3:-60}"
settle=20

[ "$(id -u)" = 0 ] || {
  echo "compositor-bench: run as root (RAPL and smaps_rollup are root-only)" >&2
  exit 1
}
uid="$(id -u "$user")"
home="$(getent passwd "$user" | cut -d: -f6)"

# Absolute paths for what runs inside the session: a transient unit gets the
# user manager's PATH, not this script's (whose runtimeInputs carry these).
MPV="$(command -v mpv)"
FOOT="$(command -v foot)"
WAYLAND_INFO="$(command -v wayland-info)"
BUSCTL="$(command -v busctl)"

# Run a command in the user's graphical session (their user manager).
in_session() { systemd-run --user -M "$user@" --quiet --collect "$@"; }

desktop="$(systemctl --user -M "$user@" show-environment | sed -n 's/^XDG_CURRENT_DESKTOP=//p')"
[ -n "$desktop" ] || {
  echo "compositor-bench: $user has no graphical session (no XDG_CURRENT_DESKTOP in the user manager)" >&2
  exit 1
}
tag="$(printf '%s' "$desktop" | cut -d: -f1 | tr '[:upper:]' '[:lower:]')"

# ~/.local/share, not ~/compositor-bench: on an impermanence machine (jens)
# $HOME is rolled back at boot and only listed directories survive. The first
# round's niri/labwc/Umbriel JSONs were lost to exactly that (2026-12-02).
outdir="$home/.local/share/compositor-bench"
mkdir -p "$outdir"
chown "$user:" "$outdir"
ts="$(date +%Y%m%dT%H%M%S)"
out="$outdir/$tag-$ts.json"

# ── Test clip: generated once, the same bytes for every compositor ─────────
clip="$outdir/clip-1080p30.mkv"
if [ ! -s "$clip" ]; then
  echo "generating test clip (one-off)…"
  ffmpeg -loglevel error -f lavfi -i "testsrc2=size=1920x1080:rate=30" -t 60 \
    -c:v libx264 -preset veryfast -pix_fmt yuv420p "$clip"
  chown "$user:" "$clip"
fi

# ── Process groups ─────────────────────────────────────────────────────────
# Classify one pid of $user by its command name (and, for python, cmdline).
group_of() {
  local comm cmd
  comm="$(cat "/proc/$1/comm" 2>/dev/null)" || return 1
  case "$comm" in
    niri | labwc | umbriel | .umbriel-wrappe* | kwin_wayland* | .kwin_wayland*) echo compositor ;;
    noctalia | .noctalia-wrapp* | plasmashell | .plasmashell-wr*) echo shell ;;
    xdg-desktop-por* | .xdg-desktop-p*) echo portals ;;
    Xwayland | xwayland-satell*) echo xwayland ;;
    kanshi | swayidle | oniri) echo helpers ;;
    uwsm* | python3* | .python3*)
      cmd="$(tr '\0' ' ' <"/proc/$1/cmdline" 2>/dev/null)"
      case "$cmd" in *uwsm*) echo session-manager ;; *) return 1 ;; esac
      ;;
    *) return 1 ;;
  esac
}

# "<pid> <group> <utime+stime ticks>" for every classified process of $user.
snapshot() {
  local pid g
  for pid in $(pgrep -u "$uid"); do
    g="$(group_of "$pid")" || continue
    # fields 14 and 15 of /proc/pid/stat, after the ")" that ends comm
    printf '%s %s %s\n' "$pid" "$g" \
      "$(sed 's/.*) //' "/proc/$pid/stat" 2>/dev/null | awk '{print $12 + $13}')"
  done
}

pss_by_group() {
  local pid g kb
  while read -r pid g _; do
    kb="$(awk '/^Pss:/ {print $2}' "/proc/$pid/smaps_rollup" 2>/dev/null)"
    printf '%s %s\n' "$g" "${kb:-0}"
  done | awk '{s[$1] += $2} END {for (g in s) printf "%s %d\n", g, s[g]}'
}

rapl_domains() { ls -d /sys/class/powercap/intel-rapl:0 /sys/class/powercap/intel-rapl:0:* 2>/dev/null; }
rapl_read() {
  local d
  for d in $(rapl_domains); do
    printf '%s %s %s\n' "$(cat "$d/name")" "$(cat "$d/energy_uj")" "$(cat "$d/max_energy_range_uj")"
  done
}

hz="$(getconf CLK_TCK 2>/dev/null || echo 100)"

# One measured window → a JSON object on stdout.
measure() {
  local before after e0 e1 t0 t1 p0 p1
  p0="$(panel_power)"
  before="$(snapshot)"
  e0="$(rapl_read)"
  t0="$(date +%s.%N)"
  sleep "$secs"
  t1="$(date +%s.%N)"
  e1="$(rapl_read)"
  after="$(snapshot)"
  p1="$(panel_power)"
  case "$p0 $p1" in "on on" | "drm:on drm:on") ;; *) false ;; esac || echo "  WARNING: panel was $p0 → $p1 during this window" >&2

  local cpu pss power
  cpu="$(join <(sort -k1,1 <<<"$before") <(sort -k1,1 <<<"$after") |
    awk -v hz="$hz" -v dt="$(echo "$t1 - $t0" | bc -l)" '
      $2 == $4 { s[$2] += ($5 - $3) / hz / dt * 100 }
      END { for (g in s) printf "%s %.3f\n", g, s[g] }' |
    jq -R -s 'split("\n") | map(select(length > 0) | split(" ") | {(.[0]): (.[1] | tonumber)}) | add // {}')"
  pss="$(pss_by_group <<<"$after" |
    jq -R -s 'split("\n") | map(select(length > 0) | split(" ") | {(.[0]): ((.[1] | tonumber) / 1024 | . * 10 | round / 10)}) | add // {}')"
  power="$(join <(sort -k1,1 <<<"$e0") <(sort -k1,1 <<<"$e1") |
    awk -v dt="$(echo "$t1 - $t0" | bc -l)" '{
      d = $4 - $2; if (d < 0) d += $3   # counter wrapped
      printf "%s %.3f\n", $1, d / 1e6 / dt }' |
    jq -R -s 'split("\n") | map(select(length > 0) | split(" ") | {(.[0]): (.[1] | tonumber)}) | add // {}')"
  jq -n --argjson cpu "$cpu" --argjson pss "$pss" --argjson w "$power" \
    --arg p0 "$p0" --arg p1 "$p1" \
    '{cpu_percent: $cpu, pss_mib: $pss, watts: $w, panel: [$p0, $p1]}'
}

start_load() {
  case "$1" in
    idle) ;;
    terminal-flood)
      in_session --unit=bench-load -- "$FOOT" -T bench-flood sh -c 'base64 /dev/urandom'
      ;;
    mpv-windowed)
      in_session --unit=bench-load -- "$MPV" --no-audio --loop=inf --hwdec=auto \
        --geometry=50%x50% --title=bench-mpv "$clip"
      ;;
    mpv-fullscreen)
      in_session --unit=bench-load -- "$MPV" --no-audio --loop=inf --hwdec=auto \
        --fs --title=bench-mpv "$clip"
      ;;
  esac
}
stop_load() { systemctl --user -M "$user@" stop bench-load.service 2>/dev/null || true; }

# ── Keep the screen on for the whole run ───────────────────────────────────
# Nobody touches the machine for ~17 min, so without this the idle chain
# fires mid-run: swayidle powers the panel off at 330 s and it stays off
# until input — the compositor then draws nothing and the run measures a
# dark screen (labwc's first run, 2026-12-02: 0 % compositor CPU, 0 W iGPU
# during the terminal flood). Two idle sources, two switches:
#   swayidle  — stopped for the run, started again on exit if it was running;
#   Noctalia  — honours logind idle inhibitors, so hold one.
# Each measured window also records the panel's power state (wlopm), so a
# run with the screen off is visible in the JSON instead of looking normal.
# Power profile: every run on "balanced". Plasma's powerdevil set
# "performance" on AC for the first Bigscreen run while niri ran balanced, so
# its package watts did not compare. Set it, restore it on exit.
profile_before="$(powerprofilesctl get 2>/dev/null || true)"
[ -z "$profile_before" ] || powerprofilesctl set balanced

swayidle_was_active=0
if systemctl --user -M "$user@" is-active --quiet swayidle.service; then
  swayidle_was_active=1
  systemctl --user -M "$user@" stop swayidle.service
fi
systemd-inhibit --what=idle --who=compositor-bench --why="measuring" sleep infinity &
inhibit_pid=$!
cleanup() {
  stop_load
  kill "$inhibit_pid" 2>/dev/null || true
  [ "$swayidle_was_active" = 0 ] || systemctl --user -M "$user@" start swayidle.service || true
  [ -z "$profile_before" ] || powerprofilesctl set "$profile_before" || true
}
trap cleanup EXIT

WLOPM="$(command -v wlopm)"
# If the panel already went dark before the run, wake it (needs
# wlr-output-power-management; harmless where the compositor lacks it).
in_session --pipe --wait -- "$WLOPM" --on '*' >/dev/null 2>&1 || true
# "on" / "off" for the internal panel. Asked inside the session through
# wlr-output-power-management (wlopm); a compositor without that protocol
# (Umbriel 0.1.0) gets the kernel's view instead: the connector's DPMS state,
# prefixed "drm:" so the two sources stay distinguishable in the JSON.
panel_power() {
  local st
  st="$(in_session --pipe --wait -- "$WLOPM" 2>/dev/null | awk '$1 == "eDP-1" {print $2}')"
  if [ -z "$st" ]; then
    st="$(cat /sys/class/drm/card*-eDP-1/dpms 2>/dev/null | head -1 | tr '[:upper:]' '[:lower:]')"
    st="${st:+drm:$st}"
  fi
  echo "${st:-unknown}"
}

# ── Context: what was measured, under which conditions ─────────────────────
ac="$(cat /sys/class/power_supply/A*/online 2>/dev/null | head -1)"
ctx="$(jq -n \
  --arg desktop "$desktop" --arg host "$(uname -n)" --arg kernel "$(uname -r)" \
  --arg ac "${ac:-unknown}" \
  --arg brightness "$(brightnessctl -m 2>/dev/null | cut -d, -f4)" \
  --arg profile "$(powerprofilesctl get 2>/dev/null || echo unknown)" \
  --arg niri "$(niri --version 2>/dev/null)" \
  --arg labwc "$(labwc --version 2>/dev/null | head -1)" \
  --arg umbriel "$(umbriel --version 2>/dev/null | head -1)" \
  --arg noctalia "$(readlink -f "/etc/profiles/per-user/$user/bin/noctalia" | cut -d/ -f4 | cut -d- -f2-)" \
  --argjson reps "$reps" --argjson secs "$secs" \
  '{desktop: $desktop, host: $host, kernel: $kernel, on_ac: $ac,
    brightness: $brightness, power_profile: $profile,
    versions: {niri: $niri, labwc: $labwc, umbriel: $umbriel, noctalia: $noctalia},
    repetitions: $reps, seconds: $secs}')"

[ "$ac" = 1 ] || echo "WARNING: not on AC power — numbers will not compare with AC runs" >&2

# Feature-matrix raw data: Wayland globals and portal interfaces, from inside
# the session.
globals="$(in_session --pipe --wait -- "$WAYLAND_INFO" 2>/dev/null |
  sed -n "s/.*interface: '\([^']*\)',.*version: *\([0-9]*\).*/\1 \2/p" |
  jq -R -s 'split("\n") | map(select(length > 0) | split(" ") | {(.[0]): (.[1] | tonumber)}) | add // {}')"
portals="$(in_session --pipe --wait -- "$BUSCTL" --user introspect \
  org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop 2>/dev/null |
  awk '$2 == "interface" {print $1}' | jq -R -s 'split("\n") | map(select(length > 0))')"

echo "measuring $desktop: ${reps}x ${secs}s per scenario (≈ $(((secs + settle) * reps * 4 / 60 + 1)) min)"
results='{}'
for scenario in idle terminal-flood mpv-windowed mpv-fullscreen; do
  runs='[]'
  for r in $(seq 1 "$reps"); do
    start_load "$scenario"
    sleep "$settle"
    echo "  $scenario run $r/$reps"
    m="$(measure)"
    stop_load
    runs="$(jq --argjson m "$m" '. + [$m]' <<<"$runs")"
    sleep 5
  done
  results="$(jq --arg s "$scenario" --argjson runs "$runs" '. + {($s): $runs}' <<<"$results")"
done

jq -n --argjson ctx "$ctx" --argjson res "$results" \
  --argjson globals "${globals:-{\}}" --argjson portals "${portals:-[]}" \
  '$ctx + {scenarios: $res, wayland_globals: $globals, portal_interfaces: $portals}' >"$out"
chown "$user:" "$out"
echo "wrote $out"
