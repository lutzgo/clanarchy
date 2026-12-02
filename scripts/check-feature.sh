#!/usr/bin/env bash
# check-feature.sh — poll upstream Nix/HM sources for features not yet landed
#
# Usage:
#   ./scripts/check-feature.sh [--notify] [feature...]
#
#   --notify   send a desktop notification (notify-send) when a feature is found
#              omit to just print to stdout
#
#   feature    one or more feature IDs to check (default: all)
#              e.g.  ./scripts/check-feature.sh umbriel-portal-remotedesktop
#
# Adding a new feature to watch:
#   1. Add a check_<feature_id>() function below.
#   2. Register it in the FEATURES array at the bottom.
#   Each function must:
#     - print a one-line status to stdout (used in --notify body)
#     - return 0 if the feature has LANDED (notify), non-zero if still absent.
#
# Run manually, or wire to a systemd timer / cron for periodic checks.
# Example one-liner to run daily via systemd user timer:
#   systemd-run --user --on-calendar=daily \
#     --unit=check-feature \
#     bash /path/to/clanarchy/scripts/check-feature.sh --notify

set -euo pipefail

NOTIFY=0
REQUESTED=()

for arg in "$@"; do
  case "$arg" in
    --notify) NOTIFY=1 ;;
    *)        REQUESTED+=("$arg") ;;
  esac
done

# ── helpers ────────────────────────────────────────────────────────────────────

# Fetch a raw file from GitHub (unauthenticated, rate-limited to 60 req/h).
# Args: owner repo ref path
github_raw() {
  curl -fsSL "https://raw.githubusercontent.com/$1/$2/$3/$4"
}

# Emit result: print msg, optionally send desktop notification.
# Args: feature_id msg landed(0=yes/1=no)
emit() {
  local id="$1" msg="$2" landed="$3"
  if [[ "$landed" -eq 0 ]]; then
    echo "[LANDED]  $id — $msg"
    if [[ "$NOTIFY" -eq 1 ]] && command -v notify-send &>/dev/null; then
      notify-send --urgency=normal \
        "clanarchy: upstream feature landed" \
        "$id\n$msg"
    fi
  else
    echo "[waiting] $id — $msg"
  fi
  return "$landed"
}

# ── feature checks ─────────────────────────────────────────────────────────────

# The Umbriel wishlist — docs/guides/umbriel-wishlist.md. Each check looks for
# the upstream feature that would retire one of our stand-ins in
# modules/desktop/umbriel/. Pattern matches on upstream files are proxies:
# a LANDED result means "go and read the change", not "safe to delete".

# Fetch a file, or fail the check with an [error] line.
fetch_or_error() {
  local id="$1"; shift
  local file
  file=$(github_raw "$@" 2>/dev/null || true)
  if [[ -z "$file" ]]; then
    echo "[error]   $id — could not fetch $2/$4 (network/rate-limit/moved?)" >&2
    return 2
  fi
  printf '%s' "$file"
}

# Touchscreen gestures in Umbriel itself → retire umbriel-gestures (lisgd).
check_umbriel_touch_gestures() {
  local f
  f=$(fetch_or_error umbriel-touch-gestures noctalia-dev umbriel main examples/config.toml) || return 2
  if grep -qiE 'touchscreen[_ ]?(swipe|gesture)|^\s*#?\s*\[gestures|edge_swipe' <<<"$f"; then
    emit umbriel-touch-gestures "Umbriel's example config mentions touchscreen gestures — compare with umbriel-gestures (umbriel-hm.nix)" 0
  else
    emit umbriel-touch-gestures "no touchscreen gestures in Umbriel's example config yet" 1
  fi
}

# RemoteDesktop in Umbriel's own portal → retire xdg-desktop-portal-uinput.
check_umbriel_portal_remotedesktop() {
  local f
  f=$(fetch_or_error umbriel-portal-remotedesktop noctalia-dev xdg-desktop-portal-umbriel main data/umbriel.portal) || return 2
  if grep -q 'RemoteDesktop' <<<"$f"; then
    emit umbriel-portal-remotedesktop "xdg-desktop-portal-umbriel offers RemoteDesktop — route it there and drop portal-uinput" 0
  else
    emit umbriel-portal-remotedesktop "xdg-desktop-portal-umbriel has no RemoteDesktop yet" 1
  fi
}

# A lone window taking the full width in the scrolling layout → retire
# umbriel-assist --autotile.
check_umbriel_adaptive_extent() {
  local f
  f=$(fetch_or_error umbriel-adaptive-extent noctalia-dev umbriel main examples/config.toml) || return 2
  if grep -qiE 'extent[a-z_]*(alone|single|only)|(alone|single|only)[a-z_]*extent|auto_extent|adaptive' <<<"$f"; then
    emit umbriel-adaptive-extent "Umbriel's example config mentions an adaptive/single-window extent — compare with umbriel-assist --autotile" 0
  else
    emit umbriel-adaptive-extent "no adaptive scrolling extent in Umbriel yet" 1
  fi
}

# A temporary dock reveal in Noctalia's IPC → retire `umbriel-assist reveal`.
check_noctalia_dock_reveal() {
  local f
  f=$(fetch_or_error noctalia-dock-reveal noctalia-dev noctalia main src/cli/schema_msg.h) || return 2
  if grep -qE '"dock-(reveal|peek|flash)"' <<<"$f"; then
    emit noctalia-dock-reveal "Noctalia has a temporary dock reveal command — use it for the swipe-up" 0
  else
    emit noctalia-dock-reveal "Noctalia has only dock-show/hide (persistent) yet" 1
  fi
}

# ── dispatch ───────────────────────────────────────────────────────────────────

# Register feature IDs → check functions here.
declare -A FEATURES=(
  [umbriel-touch-gestures]=check_umbriel_touch_gestures
  [umbriel-portal-remotedesktop]=check_umbriel_portal_remotedesktop
  [umbriel-adaptive-extent]=check_umbriel_adaptive_extent
  [noctalia-dock-reveal]=check_noctalia_dock_reveal
)

if [[ "${#REQUESTED[@]}" -eq 0 ]]; then
  REQUESTED=("${!FEATURES[@]}")
fi

any_landed=0
for id in "${REQUESTED[@]}"; do
  fn="${FEATURES[$id]:-}"
  if [[ -z "$fn" ]]; then
    echo "[unknown] $id — no check registered for this feature"
    continue
  fi
  if "$fn"; then
    any_landed=1
  fi
done

# Exit 0 if at least one feature landed (useful for scripting: && do_something).
[[ "$any_landed" -eq 1 ]]
