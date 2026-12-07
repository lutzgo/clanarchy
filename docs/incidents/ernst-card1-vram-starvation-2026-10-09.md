# ernst: card1 VRAM starvation crash-looped the TV, 2026-10-09 (resolved)

## What happened

The living-room session crash-looped for eleven minutes: a language model took
VRAM the compositor needed. It ended by itself when the model's idle timer
expired. Kernel at every abort:

```
amdgpu: [drm] *ERROR* Not enough memory for command submission!
amdgpu_dm_plane_helper_prepare_fb: Failed to pin framebuffer with error -12
```

gamescope answers a failed DRM commit with `abort()`; there is no degraded mode.

## Causes

1. **A model was sized against an idle card.** The card is never idle: the TV
   session holds a framebuffer on it. The sizing argument lived in a comment,
   where nothing checked it.
2. **Nothing reclaimed the card when a session started.** llama-swap arbitrates
   only the processes it spawns.
3. **The triggering consumer (karakeep) had no backoff**, and offers no setting
   for one.

The display manager's restart limits never fired: the compositor dying does
not restart the unit, which stayed `active`; the *session* was relogging.

## Fixes

- **A VRAM reserve the evaluator enforces**: `vram.totalMiB` and the session
  baseline are declared in `clanarchy.local-ai`; a model set that does not fit
  next to the reserve fails evaluation.
- **The model was made to fit** (measured with the session baseline subtracted).
- **Reclaim on session start, and a crash-loop breaker**: the session unbinds
  models before it starts, and five unexpected starts in ten minutes demote it
  down `crashLoop.fallbackChain` (Kodi, then the desktop).
- A **karakeep gate** was added and **removed on 2026-10-12**: it never saved a
  bookmark (karakeep's three retries still fail), cost five follow-up fixes and
  one outage, and its watchdog took the model from mneme, Assist and OpenCode
  during games. Accepted instead: while a game holds the card, karakeep's
  tagging jobs fail and are re-run by hand.

## Traps worth remembering

- **A unit can stay `active` while its payload dies nine times.** Check *which*
  thing restarts before reaching for `StartLimitBurst`.
- **Measure a model on an empty card**; on a busy one you measure the sum.
  A headroom figure without its baseline is useless.
- **`ExecStopPost` runs in the unit's sandbox**; to call `systemctl` from a
  `User=` unit with `NoNewPrivileges` it needs the `+` prefix.
- **`cmd | jq … || echo fallback`**: the `||` binds to the whole pipeline and
  `jq` exits 0 on empty input, so the fallback never runs. Branch on what is
  known (`systemctl is-active`) first.
- **Two units binding one address are not "mutually exclusive by the bind"**,
  and **`Conflicts=` stops the loser without ordering the stop** (systemd.unit(5)).
  Hand over with an explicit ordered script, and exercise it on the live
  machine before deploying.
- **A `try-restart` inside an activation can be cancelled** as a duplicate job;
  order the unit `After=` what it bounces, and `-`-prefix it if it must never
  block.

## Still open

A game started while a model is resident still makes the next model load fail
until the idle timeout; that is the intended TV-wins behaviour. Preempting
from Steam's launch path would close it.
