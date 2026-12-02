# Compositor trial: niri vs labwc vs Umbriel (jens)

**Question:** can [Umbriel](https://docs.noctalia.dev/umbriel/) replace both
niri (scrolling; miralda, jens, birte, ernst's TV desktop) and labwc
(floating; biene)? Umbriel comes from the Noctalia project and has scrolling,
stacking, dwindle and master layouts, chosen per workspace. Stylix stays the
theme source either way.

**Setup:** jens carries all three as greeter sessions. niri remains the
inventory role and the greeter default; the one-password autologin starts
Umbriel (since 2026-12-02).

| Session | Started by | Config |
|---------|-----------|--------|
| niri    | UWSM → `niri-session` | `modules/desktop/niri*.nix` |
| labwc   | UWSM → `labwc` | `modules/desktop/labwc*.nix` (biene's binds) |
| Umbriel | its own `start-umbriel`, **no UWSM** | `modules/desktop/umbriel*.nix` |
| Plasma Bigscreen | `plasma-bigscreen-wayland` (KWin) | `modules/desktop/plasma-bigscreen-trial.nix` |

Plasma Bigscreen is the TV shell parked for ernst (`modules/desktop/bigscreen.nix`
failed in a container, for want of a seat). On jens it is a plain session with
a real seat. Enabling plasma6 would change three things for *every* session;
the trial module pins all three back to jens' values without Plasma: the
default session (niri), the Stylix Qt platform (qtct + kvantum, not kde +
breeze), and `SSH_ASKPASS`. What it still adds everywhere: the KDE and
KWallet portals (used only in KDE sessions), geoclue, kwallet in the `login`
PAM stack, and the accessibility bus.

To end the trial, remove the three imports and the `labwc`/`umbriel` blocks
from `machines/jens/configuration.nix`.

## Why Umbriel runs without UWSM

`start-umbriel` (package `bin/`, units in `lib/systemd/user/`) already does
everything UWSM does for us:

- imports the environment into systemd and D-Bus;
- runs the compositor as `umbriel.service` (Type=notify, `session.slice`);
- `umbriel-session.target` binds `graphical-session.target` and pulls XDG
  autostart;
- `umbriel-shutdown.target` ends the session cleanly.

Valent, Nextcloud, swayidle and the Noctalia plugin-source unit are all
`graphical-session.target` units, so they start unchanged. Noctalia and
KeePassXC are user units under `umbriel-session.target`. Keybinds launch apps
in their own scope with `systemd-run --user --scope`, which is what
`uwsm app --` did.

niri has the same native support (`niri-session`). Under UWSM it is managed
twice today. labwc has none, so labwc is the reason UWSM exists here.

## What changed for every machine

Only for jens, where more than one compositor is enabled. Single-compositor
machines evaluate as before:

- **Portals.** labwc's choice moved to `labwc-portals.conf`. The `common`
  fallback is one step weaker than niri's `mkDefault`. niri sessions were never
  on `common`: nixpkgs' `programs.niri` writes `niri-portals.conf` with
  `gnome;gtk`, and that file wins.
- **Monitor-off.** swayidle is one unit for all sessions. With several
  compositors, its timeout dispatches on `$XDG_CURRENT_DESKTOP` at run time:
  `niri msg`, `umbriel msg dpms-*`, or `wlopm`.
- **kanshi.** It only runs in a labwc session (`ExecCondition`). Otherwise it
  would push labwc's output profile onto niri and Umbriel.

## Measuring

Log into one session on jens, keep it on AC power with brightness at a fixed
value, and leave the machine alone. Then, from another machine:

```bash
ssh root@jens compositor-bench          # lgo, 3 repetitions, 60 s each
```

It runs as root (RAPL energy and other users' `smaps_rollup` are root-only).
The workloads run inside the session as transient units of lgo's user manager:

- idle
- a foot base64 flood
- mpv 1080p windowed
- mpv 1080p fullscreen

For each it records CPU % and PSS per process group, and mean watts per RAPL
domain (`package-0`, `core`, `uncore` = iGPU). The groups are compositor,
shell, portals, xwayland, helpers, and session-manager. Session-manager is
UWSM and is reported separately, so it does not count against niri or labwc.

Results land in `~lgo/.local/share/compositor-bench/<desktop>-<timestamp>.json` (persisted; plain `~/compositor-bench` was wiped by the impermanence rollback), together
with the session's Wayland globals (`wayland-info`) and portal interfaces.
Repeat for each session, logging out and back in between.

## Feature checklist (hands-on, per session)

- **Gaming:** a Steam game via Xwayland and one native; the `wp_color_manager_v1`
  (HDR) and `wp_tearing_control_v1` globals; VRR (`vrr_capable` of eDP-1);
  Noctalia night light (gamma); fullscreen direct scanout.
- **Valent:** pairing, notifications, clipboard both ways, media control, file
  share, **remote input from the phone**. The Umbriel portal implements
  ScreenCast, Screenshot, GlobalShortcuts and InputCapture, but *not*
  RemoteDesktop.
- **Desktop:**
  - screencast from OBS and the browser
  - OBS virtual camera
  - lock and fingerprint
  - idle → lock → monitor off → resume
  - fractional scaling
  - Xwayland HiDPI
- **Touch and pen:** touch gestures and the on-screen keyboard (niri uses the
  niri-tablet patches), plus tablet and pen.
- **Noctalia:** the workspace widget.
- **Maturity:** config reload, the validator, release cadence.
