# @clanarchy/machine-type

Assigns each machine to a hardware/role archetype, applying only the relevant
role module rather than importing all modules everywhere.

## Roles

| Role     | Description |
|----------|-------------|
| `laptop` | GPU drivers, power management, lid-switch. Optional Framework hardware support (`settings.framework.enable`). |
| `server` | SSH hardening, nix store optimisation, weekly GC. |
| `htpc`   | Couch machine: Steam Big Picture, Kodi or Plasma Bigscreen, and the fleet's Umbriel + Noctalia desktop, switchable at runtime. |
| `vm`     | QEMU/KVM guest tools on top of the server baseline. |
| `rpi`    | Raspberry Pi redistributable firmware. Boot loader configured per-machine. |

## HTPC settings

| Setting | Description |
|---------|-------------|
| `user` | The couch user. Owns the session state dir; may restart the display manager. |
| `defaultSession` | `gamescope` \| `kodi` \| `desktop` \| `bigscreen` — where to land before any choice is made. (`plasma`, the desktop arm's old name, is still accepted by the switcher.) |
| `autologin.enable` | Passwordless autologin for the couch user (greetd `initial_session`). A session that ends on its own is logged back in by the wrapper, instead of leaving the greeter on the TV; only an explicit log-out reaches noctalia-greeter. |
| `display.gpuPciAddress` | PCI address of the GPU the TV hangs off. Set it: the session then waits for a connected output there before starting a compositor, instead of segfaulting against a TV that is switched off. |
| `bigscreen.enable` | Plasma Bigscreen as a second media mode beside Kodi, run natively on the host (`modules/desktop/plasma-bigscreen.nix`). |

## Switching sessions

No terminal needed:

| From | Do | Lands in |
|------|----|----------|
| Big Picture | power menu → **Switch to Desktop** | desktop (Umbriel) |
| Big Picture | Library → **Media Mode** | Kodi |
| Kodi | power menu → **Exit** | Big Picture |
| Kodi | Favourites → **Gaming Mode** / **Desktop** / **Bigscreen** | Big Picture / desktop / Bigscreen |
| Bigscreen | apps → **Gaming Mode** / **Media Mode** / **Desktop** | Big Picture / Kodi / desktop |
| desktop | launcher → **Return to Gaming Mode** / **Return to Media Mode** / **Bigscreen** | Big Picture / Kodi / Bigscreen |
| desktop, Bigscreen | log out | noctalia-greeter |

Over SSH: `clanarchy-session-select gamescope|kodi|bigscreen|desktop|logout`,
as the couch user. See [the HTPC guide](../docs/guides/htpc-bigscreen.md) for
Bigscreen's history (an nspawn container until 2026-12).

## Usage

```nix
# clan.nix
inventory.instances.machine-type = {
  module.input = "self";
  module.name  = "@clanarchy/machine-type";
  roles.laptop.machines.miralda.settings.framework.enable = true;
  roles.laptop.machines.biene = {};
  roles.server.machines.homeserver = {};
};
```
