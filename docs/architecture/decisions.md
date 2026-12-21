# Decisions that bite

Things whose reason is not visible from the code, and which someone will
otherwise "fix". Where the reason already lives next to the code, this page is a
pointer rather than a second copy — a duplicated rationale is one that drifts.

## Pointers

| Decision | Where the reasoning lives |
|---|---|
| `~/.gnupg/scdaemon.conf` must contain `disable-ccid`, or scdaemon races pcscd and reports "No such device" with the key present | `modules/users/lgo.nix` |
| `pinentry-qt`, never `pinentry-gnome3` — the latter needs `gnome-keyring-daemon`'s system prompter; under niri every PIN prompt failed silently | `modules/hardware/yubikey.nix` |
| pcscd needs a polkit rule via `security.polkit.extraConfig` (not `extraRules`), because SSH sessions have no "active" logind session | `modules/hardware/zsa.nix`, `modules/hardware/yubikey.nix` |
| greetd: never give a greeter a cache it writes outside a persisted directory, and never add TTY systemd overrides to the unit (tuigreet 0.9.1 panicked on a stale `--remember-session` cache after rollback, and greetd then hit its restart limit). noctalia-greeter's state is `/var/lib/noctalia-greeter`, persisted | `modules/desktop/desktop-common.nix` |
| Why birte is btrfs — and why that is not a separate decision from its channel | `modules/rootfs.nix` |
| Why hibernation is refused on a ZFS root, and therefore on every stable machine | `modules/roles/laptop.nix` |
| Why LUKS is opt-in on the btrfs template but ZFS encryption is on by default | `modules/disko/btrfs.nix` |
| Do **not** set `gtk.iconTheme` in `home-manager.sharedModules` — it conflicts with Stylix's GTK target and breaks HM activation for the affected user | `modules/icon-theme.nix` |
| Machine composition: what `commonBase` and `commonHeadful` exist for | `lib/mk-machine.nix`, and [modules.md](modules.md) |
| One Hermes container and one mneme per person, a family agent for voice with no ledger, and a Paperless tag enforced in code rather than by permissions | `service-modules/local-ai.md` ("One agent per person") |

## One compositor: Umbriel replaced niri and labwc (2026-12)

Measured on jens (Framework 12) with the same Noctalia shell in every
session, balanced power profile, on AC; compositor CPU % for idle / terminal
flood / mpv windowed / mpv fullscreen, then package power in W:

| Session | CPU % | Package W | Compositor PSS |
|---|---|---|---|
| niri | 1.6 / 15.6 / 11.1 / 6.1 | 4.13 / 15.67 / 5.66 / 5.06 | 81 MiB |
| labwc | 0.8 / 5.0 / 6.3 / 4.3 | 4.11 / 15.45 / 5.22 / 5.04 | 55 MiB |
| Umbriel | 1.1 / 7.2 / 7.8 / 5.1 | 4.08 / 15.65 / 5.43 / 5.06 | 87 MiB |
| Plasma Bigscreen (KWin) | 0 / 12.8 / 6.7 / 6.7 | 3.63 / 15.64 / 5.04 / 5.02 | ~190 MiB |

Power is a wash; Umbriel sits between labwc and niri on CPU. What decided it
is features: Umbriel picks a layout per workspace (scrolling like niri,
stacking like labwc), and alone among the three offers HDR
(`wp_color_manager_v1`) beside tearing control. So one compositor in three
**flavours** (`clanarchy.desktop.umbriel.flavour`: keyboard, mouse, touch)
replaced two compositors, and with them UWSM (Umbriel's `start-umbriel`
runs the session as systemd user units) and regreet (noctalia-greeter, which
the Noctalia shell themes). Bench tooling and the trial guide are gone; the
report is lgo's artifact "Compositor trial" (2026-12-02).

What Umbriel and Noctalia still lack runs as small stand-ins listed in
[the Umbriel wishlist](../guides/umbriel-wishlist.md), each to be deleted
when upstream catches up — check with `scripts/check-feature.sh`.

Valent's remote input worked only in Plasma during the trial (KDE's
RemoteDesktop portal); the uinput portal backend is what brings it to
Umbriel.

## `stylix.polarity` is load-bearing, not cosmetic

It is the single source of truth for which side of the palette the fleet is on,
and three things outside Stylix read it:

- `modules/icon-theme.nix` picks the Papirus source variant from it.
- `modules/desktop/noctalia-hm.nix` derives `colorSchemes.darkMode` from it, and
  Noctalia feeds that to gsettings `color-scheme` — so GTK apps get dark chrome
  on a light desktop if the two disagree.
- `modules/stylix-base.nix` sets it to `lib.mkDefault "dark"` precisely so a
  theme can override it.

A new light theme must set `polarity = "light"` in its `palettes.nix` entry. The
base16 scheme alone will not flip any of the above.

## Impermanence is enforced, not assumed

Both backends roll root **and** home back on boot. The snapshots are **not**
created automatically, and a machine missing them silently is not impermanent at
all — which is what happened to ernst for a month.
`clanarchy-impermanence-check.service` now fails loudly when they are absent. If
a deploy reports it, that machine is accumulating state outside `/persist`.

The shared system-level persist set is in `modules/rootfs.nix`; modules add
their own (e.g. `/var/lib/libvirt`, `/var/lib/private/ollama`,
`/var/lib/clanarchy-session`), and per-user paths are declared in
`modules/users/*.nix`.

**`/var/lib/zerotier-one` is deliberately not persisted**, despite what earlier
revisions of this documentation claimed. clan-core sources each node's identity
from a clan var, so it is redeployed from sops on every boot and survives
rollback without `/var/lib` state. Persisting it would add a second, competing
source of truth for the node ID.

## Game libraries sit outside the rollback path

birte's `@games` subvolume and ernst's `zdata/games` dataset are symlinked into
the gaming user's home by a tmpfiles `L+` rule that re-forces the link after
every rollback. Two reasons they are not mounted straight at
`~/.local/share/Steam`:

- that path is restored as an impermanence bind-mount, which would shadow
  anything mounted underneath it; and
- keeping the library on its own subvolume/dataset lets it carry `nodatacow`
  (CoW badly fragments large, repeatedly-rewritten game files) without imposing
  that on `@home`.

A `d` tmpfiles rule fixes ownership, since a fresh subvolume or dataset is
`root:root`.

## One nixpkgs, and where its overlay and config are applied

There used to be a second instance, `pkgs-unstable`, injected as a module arg
for packages the stable channel lacked. Since #368 the fleet tracks clan-core
`main` with nixpkgs-unstable as its only tree, and that argument is gone.

Overlay and `nixpkgs.config` go on **modules**, not only on `pkgsForSystem`:
with clan-core main, `pkgsForSystem` (clan.nix) reaches only the copies clan
builds to run vars generators, never the deployed `nixosConfigurations`. The
overlay is applied in `modules/base.nix`; `allowUnfree` is set per machine.
Until #406 the overlay was wired only through `pkgsForSystem` and applied to
no machine at all.

## The theme registry

`modules/themes/palettes.nix` is data (one entry per known-good theme:
`scheme`, `polarity`, optional `fontSizes`); `default.nix` is the mechanism. It
replaced one ~75-line file per theme, of which ~65 lines were a byte-identical
copy of the ImageMagick wallpaper generator. Adding a theme is one entry;
switching is one line in a machine's `configuration.nix`; a typo names the valid
alternatives instead of silently defaulting.

## lgo's editor: govim (Neovim)

govim is a flake input built on nvf, configured through `programs.nvf.settings`.
nvf's home-manager option namespace is declared at NixOS level
(`home-manager.sharedModules`): a per-user import cannot bootstrap its own
option types. `EDITOR`/`VISUAL`, Zellij's `Alt+e` and Yazi's `e` open `nvim`.
Helix was removed on 2026-12-07; there is no editor option any more.

`roles.opencode` decides whether govim is present from NixOS config (user is lgo
and lgo is enabled), not by probing `options`: using `options` to shape a
module's own attributes is infinite recursion.

## `push`

Reads the gh token at runtime to construct the HTTPS remote URL, which is what
makes pushing work on a machine where `~/.config/git` is a read-only
impermanence bind-mount. Never combine it with `git push -u`: that bakes the
token into `.git/config`.

## Home Assistant left the nspawn tier

The tier rule says a service with a first-class NixOS module goes in an nspawn
container, and Home Assistant has one. It moved anyway (2026-11), to a Home
Assistant OS guest (`@clanarchy/haos`), because the add-ons need the Supervisor
and nixpkgs' Core build can't have one. Core-on-NixOS also meant `--skip-pip`:
integrations installed through HACS silently lacked their Python requirements,
and keeping up with that took a dependency checker, hand-kept `extraPackages`
and a long list of per-package overrides.

What it costs: the repo no longer describes Home Assistant's own configuration.
That now lives in the guest's disk, covered by ZFS snapshots of the zvol and
by HA's own backups. The repo still owns everything around the guest: CPU, RAM,
disk, NICs, USB passthrough and the bridge filter in front of it.

The precedent is narrow. It doesn't license moving other services into
appliance VMs. The reason was a capability the module can't provide, not
convenience.
