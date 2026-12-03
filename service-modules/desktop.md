# @clanarchy/desktop

Assigns each machine a desktop environment by importing and enabling only the
relevant desktop module. Replaces the previous pattern of importing all
`modules/desktop/*.nix` into every machine and toggling them via enable flags.

## Roles

| Role      | Description |
|-----------|-------------|
| `umbriel` | Umbriel Wayland compositor, Noctalia shell, noctalia-greeter — in a flavour. |
| `kde`     | KDE Plasma 6 with SDDM Wayland session. |

`niri` and `labwc` were roles until 2026-12; Umbriel replaced both
(see `docs/architecture/decisions.md`).

## Umbriel settings

| Setting | Default | Description |
|---------|---------|-------------|
| `flavour` | `"keyboard"` | `keyboard`: scrolling columns, niri's binds, no dock. `mouse`: floating windows opening maximized, title bars, dock on an empty workspace, workspace 9 tiles adaptively. `touch`: every window full-screen, dock and bar on an empty workspace, touchscreen edge swipes. |
| `display.scale` | `1.25` | Output scale factor for eDP-1 |
| `input.pointerSpeed` | `0.4` | Touchpad/mouse acceleration (-1.0 to 1.0) |

Everything else (look, KeePassXC/Nextcloud autostart, fingerprint, the remote
input portal) is a `clanarchy.desktop.umbriel.*` option set in the machine's
own configuration — see `modules/desktop/umbriel.nix`.

## Usage

```nix
# clan.nix
inventory.instances.desktop = {
  module.input = "self";
  module.name  = "@clanarchy/desktop";
  roles.umbriel.machines.miralda = {};                                  # keyboard
  roles.umbriel.machines.biene.settings.flavour = "mouse";
  roles.umbriel.machines.birte.settings.flavour = "touch";
};
```
