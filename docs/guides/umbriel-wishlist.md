# The Umbriel wishlist

What the fleet's desktop (Umbriel + Noctalia, `modules/desktop/umbriel*.nix`)
needs that Umbriel or Noctalia do not do yet, and the stand-in this repo runs
for each until they do. Each stand-in is meant to be **deleted** once
upstream has the feature, so this page says what to look for.

Check on every Umbriel or Noctalia bump:

```sh
./scripts/check-feature.sh          # all wishlist checks; [LANDED] = go and read
```

A `[LANDED]` line is a pattern match on an upstream file, not proof. Read the
change, try it on jens, then drop the stand-in.

## The list

| # | Wanted | Who needs it | Stand-in here | Retire when | Check |
|---|--------|--------------|---------------|-------------|-------|
| 1 | Touchscreen gestures (edge swipes) | touch flavour (birte, ernst), every convertible (jens, laptop and tablet mode) | `umbriel-gestures`: lisgd on the touchscreen (`umbriel-hm.nix`) | Umbriel has touchscreen swipe bindings | `umbriel-touch-gestures` |
| 2 | Swipe up to reveal the dock over windows | mouse and touch flavours | `umbriel-assist reveal` (`umbriel/assist.py`): switches Noctalia's `smart_auto_hide` off until the focus changes; bound to the lisgd bottom-edge swipe and to a 4-finger touchpad swipe (libinput-gestures) | Noctalia has a temporary dock reveal | `noctalia-dock-reveal` |
| 3 | Adaptive scrolling: one window full width, two at half | keyboard flavour, mouse flavour's workspace 9 | `umbriel-assist --autotile` (`umbriel/assist.py`), driven by `umbriel subscribe` | Umbriel's scrolling layout sizes a lone column itself | `umbriel-adaptive-extent` |
| 4 | RemoteDesktop portal (Valent "Remote input" from the phone) | every machine | `xdg-desktop-portal-uinput` (`umbriel/portal-uinput.py`): RemoteDesktop on `/dev/uinput`, routed in `xdg.portal.config.umbriel` | xdg-desktop-portal-umbriel offers RemoteDesktop | `umbriel-portal-remotedesktop` |
| 5 | Monitor power off/on from swayidle | every machine | none needed: `umbriel msg dpms-off/on` (`noctalia-hm.nix`) | — | — |
| 6 | Dock and bar only on an empty workspace | mouse and touch flavours | none needed: Noctalia's `smart_auto_hide` works under Umbriel (it reads `UMBRIEL_SOCKET`); it never did under labwc | — | — |

## Notes per item

**1. Gestures.** lisgd sees raw touch and does not consume it, so an app
under the finger gets the touch too. Hence edge-anchored swipes only:

| Swipe | Action |
|-------|--------|
| 1 finger up from the bottom edge | dock (mouse/touch) or launcher (keyboard flavour) |
| 2 fingers up from the bottom edge | on-screen keyboard |
| 1 finger down from the top edge | Noctalia control center |
| 1 finger in from the right / left edge | next / previous workspace |
| 3 fingers left / right | next / previous column (window) |
| 3 fingers up | overview |

On a convertible, `umbriel-autorotate` writes the orientation to
`$XDG_RUNTIME_DIR/umbriel-orientation` and restarts `umbriel-gestures`, which
passes it to lisgd as `-o` (normal 0, 90 → 1, 180 → 2, 270 → 3). **The
direction of that mapping is unverified**: if swipes are turned the wrong way
after a rotation on jens, swap 1 and 3 in `umbriel-hm.nix`.

**2. Reveal.** `noctalia msg dock-show` is not a reveal: it persists
`[dock] enabled = true` and smart hiding keeps the dock hidden over windows.
`noctalia msg config-set dock.smart_auto_hide false` does reveal it, and
`bar-auto-hide-set off` the bar (touch flavour). Measured on a headless
Umbriel with Noctalia 5.4.1, 2026-12-02.

**3. Autotile.** Umbriel's extent actions act on the focused window only, so
the helper focuses, resizes and gives the focus back. It acts on the
transitions to one column and from one to two; three and more keep the
default half width, and a width set by hand is not fought.
`window_rule.match.is_only_window` exists in Umbriel's schema, but a rule
applies when a window maps — it can widen the first window, not shrink it
again when a second arrives.

**4. Remote input.** Valent 1.0 drives the portal's `Notify*` calls
(libportal: `xdp_session_pointer_motion`, `…_keyboard_key` with keysyms), not
`ConnectToEIS`, so the backend answers those and offers RemoteDesktop
version 1. Keysyms become keycodes through the session's XKB layout (from
`clanarchy.locale.keyboard`), with Shift/AltGr held as needed. A keysym the
layout cannot type (`ä` on a US layout) is dropped and logged. There is no
permission dialog — any process of the user can already write `/dev/uinput`
(the `uinput` group) — and a notification names the app that got control.

## Also watch

- **Noctalia ≥ 5.6** has a richer Umbriel backend than the pinned 5.4.1. Bump
  the `noctalia` input on its own, not alongside a desktop change.
- **Panel orientation.** niri applied the DRM "panel orientation" property by
  itself; Umbriel (wlroots) does not, so birte carries an explicit
  `transform = "270"` (`machines/birte/configuration.nix`). Drop it if
  Umbriel starts honouring the property.
