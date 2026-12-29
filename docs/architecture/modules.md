# Modules and clan services

Where the shared code lives. Adding something new:
[adding a module](../guides/adding-a-module.md).

## Composition

- `flake.nix` — inputs, devShell, flake `checks`, and the `clan.machines.*`
  blocks. Each uses helpers from `lib/mk-machine.nix`.
- `lib/mk-machine.nix` — `mkModuleArgs`, `stylixKmsconFix`, and the two shared
  import lists: **`commonBase`** (every machine) and **`commonHeadful`**
  (`commonBase` + stylix + display + NM DNS routing + apps + immich-upload +
  the Umbriel desktop + the user modules, all inert until enabled).
  `ernst` takes `commonBase`; the others take `commonHeadful`. **Which desktop
  and which people a machine has is set in its `configuration.nix`**
  (`clanarchy.desktop.umbriel.enable`, `clanarchy.users.<name>.enable`), not
  in the inventory.
- `lib/overlays.nix` — the nixpkgs overlays, applied in **two** places:
  `nixpkgs.overlays` in `modules/base.nix` (every deployed machine) and
  `pkgsForSystem` in `clan.nix` (only the copies clan builds to run vars
  generators). With clan-core main, `pkgsForSystem` never reaches
  `nixosConfigurations.<name>`; until #406 the overlay was wired only there
  and applied to no machine at all.
- `clan.nix` — clan-core metadata, `pkgsForSystem` (vars generators only, see
  above), and the `inventory.instances` that assign roles per machine.
- `vars/` — generated secrets and configs (clan vars).

## `modules/` — shared NixOS modules

### Base and filesystem

| File | Purpose |
|------|---------|
| `base.nix` | Universal defaults: EFI boot, Plymouth, flakes, openssh baseline, zsh |
| `rootfs.nix` | `clanarchy.rootfs` = `zfs` \| `btrfs`, plus the persist paths both backends share. **Stated per machine, no default** — it describes the disk, so a new machine that forgets fails an assertion instead of inheriting a guess. Changing it is a reinstall. (It was once derived from a `clanarchy.channel` option; that option and the derivation are gone — see the header of `modules/rootfs.nix`.) |
| `zfs-impermanence.nix` | ZFS backend: root **and** home roll back to `@blank` on boot (stage 1) |
| `btrfs-impermanence.nix` | btrfs backend: `@root` and `@home` roll back to `@root-blank` / `@home-blank`, seeded on first boot |
| `disko/base.nix` | Single-disk ZFS helper: 1G ESP + optional swap + `zroot`. Parameters: `device`, `enableSwap`, `swapSize`, `encryptSwap`, `enableEncryption` |
| `disko/btrfs.nix` | Single-disk btrfs sibling: 1G ESP + optional swap + `@root`/`@nix`/`@home`/`@persist`/`@games` |
| `vm-variant.nix` | QEMU-friendly overrides for `nixos-rebuild build-vm` |

Both impermanence backends are imported unconditionally and each guards its own
body on `clanarchy.rootfs`, the same pattern as `channel.nix`.

### Hardware and locale

| File | Purpose |
|------|---------|
| `locale.nix` | `clanarchy.locale`: language + keyboard layout/variant/options |
| `hardware/cpu.nix` | Intel/AMD microcode selection |
| `hardware/gpu.nix` | GPU driver selection (AMD/Intel/NVIDIA) |
| `hardware/display.nix` | `clanarchy.display.scale`: console font/mode scaling for boot and TTY |
| `hardware/printing.nix` | CUPS + hplip + SANE |
| `hardware/yubikey.nix` | pcscd + GnuPG agent (pinentry-qt wrapper) + polkit rule |
| `hardware/zsa.nix` | ZSA keyboards (Voyager et al). Inert until enabled |
| `hardware/convertible.nix` | `clanarchy.hardware.convertible`: touch-first hardware (jens, birte). iio-sensor-proxy for auto-rotation, wvkbd following tablet mode. Fleet-wide but inert elsewhere, because the shared `umbriel-hm.nix` reads the option (rotation, edge swipes, OSK binds) |
| `icon-theme.nix` | `clanarchy.iconTheme`: Stylix-recoloured Papirus; source variant follows `stylix.polarity` |

### Networking

| File | Purpose |
|------|---------|
| `networking/mdns.nix` | Avahi / mDNS — `<hostname>.local` across LAN + ZeroTier |
| `networking/resolved.nix` | systemd-resolved defaults: public FallbackDNS, no global DNS/search (per-link only, so roaming does not break) |
| `networking/skynet-dns-nm.nix` | NM machines: extends the clan-created "home" wifi profile so Technitium is the sole resolver whenever the home LAN is active |
| `networking/initrd-ssh.nix` | Opt-in stage-1 SSH for remote pool/passphrase unlock. Requires `boot.initrd.systemd.enable` |
| `networking/clan-known-hosts.nix` | Pins every clan machine's host key on every address it answers on. Fleet-wide, because any machine may be the one deploying and the address clan picks depends on which path answers first |
| `nix-remote-builder.nix` | Distributed Nix builds; both roles off by default |
| `nix-cache.nix` | `clanarchy.nixCache`: Harmonia on ernst serves its store, signed, on its ZeroTier address to the fleet's ZeroTier addresses only; clients add it as an `extra-substituter` (priority 50, after cache.nixos.org). The key is ernst's `nix-cache-signing` var; until it exists, clients warn and skip it. Both roles off by default |

### Desktop

| File | Purpose |
|------|---------|
| `stylix-base.nix` | Shared stylix baseline: fonts (Monaspace), cursor, `targets.plymouth`, polarity |
| `themes/palettes.nix` | The theme registry — one data entry per known-good theme |
| `themes/default.nix` | Declares `clanarchy.theme` as an enum over those keys and applies it |
| `wallpapers/nix-anarchy.nix` | Per-workspace nix-anarchy SVG wallpapers, recoloured to the active palette |
| `desktop/desktop-common.nix` | Shared NixOS bits for the Umbriel/Noctalia desktop: pipewire, fonts, NetworkManager, polkit |
| `desktop/greeter.nix` | `clanarchy.desktop.greeter.enable`: noctalia-greeter under greetd, its persisted state, accounts-daemon. Every headful machine but birte (Jovian's Gaming Mode is built on SDDM) |
| `desktop/gamescope.nix` | `clanarchy.desktop.gamescope`: Steam + Proton-GE for its `users`, their `.steam` persisted, each library at `<libraryRoot>/<user>` linked to `~/.local/share/Steam`, and (`session.enable`) the nixpkgs gamescope Steam session — a "Steam" entry at the greeter, with a `steamos-session-select` that ends it back to the greeter. miralda, jens, ernst (couch arm), birte (Steam only; Jovian owns its session) |
| `desktop/noctalia-hm.nix` | Shared HM: Noctalia settings, starship, swayidle, packages, activation hooks |
| `desktop/foot-hm.nix` | Shared HM: foot terminal (Stylix-themed) |
| `desktop/umbriel.nix` | Umbriel, the machine side (`clanarchy.desktop.umbriel`: enable, display scale, outputs, pointer speed, fprintd, remote input): portals (incl. the uinput RemoteDesktop backend), gnome-keyring, fprintd, V4L2 loopback. No UWSM — `start-umbriel` runs the session as systemd user units |
| `desktop/umbriel-hm.nix` | Umbriel, the person side (`clanarchy.umbriel`: flavour keyboard/mouse, `lgoLook` and the look options, autotile, KeePassXC/Nextcloud autostart — set in the user modules, tuned per machine via `home-manager.users.<name>.clanarchy.umbriel`): the TOML config per flavour (validated at build time), Noctalia/KeePassXC units, autorotate, edge swipes (lisgd), touchpad swipes, umbriel-assist |
| `desktop/umbriel/` | Stand-ins for what Umbriel/Noctalia lack (see `docs/guides/umbriel-wishlist.md`): `assist.py` (swipe-up dock reveal, adaptive tiling), `portal-uinput.py` (RemoteDesktop for Valent) |
| `desktop/kodi.nix` + `desktop/kodi/` | `clanarchy.desktop.kodi`: Kodi (`windowing` gbm or wayland) with its add-ons (Jellyfin, YouTube, Tvheadend, MediathekView, Immich, Navidrome — the out-of-tree ones in `kodi/`), the settings it pins or repairs before every session start (guisettings, skin, joystick driver, favourites), `~/.kodi` persistence, phone-remote ports and its Steam entry. ernst |
| `desktop/plasma-bigscreen.nix` | Plasma Bigscreen as a native session (ernst's second media mode): plasma6 without SDDM, the QML path, DrKonqi defused, Plasma env shed from other sessions |

### Roles

| File | Purpose |
|------|---------|
| `roles/laptop.nix` | fwupd, thermald (Intel), power-profiles-daemon, weekly GC, lid-switch handling. `hybridSleep` defaults on only for a btrfs root and asserts its three preconditions, so hibernation cannot be half-configured |
| `roles/server.nix` | Headless baseline: no GUI packages, `execWheelOnly`, store optimisation |
| `roles/htpc.nix` | `clanarchy.roles.htpc`, imported and enabled by `machines/ernst/htpc.nix`: the gamescope Steam session, Kodi and Plasma Bigscreen (the desktop) behind one wrapper session (greetd autologin), switched at runtime with the same mode words as Jovian on birte (`gamescope` / `desktop` / `kodi`). Also arbitrates the TV's claim on a GPU shared with ROCm compute, and demotes a crash-looping session instead of letting the display manager relogin it forever |
| `roles/vm.nix`, `roles/rpi.nix` | VM guest tools; Raspberry Pi firmware (gerald) |

### Users and apps

| File | Purpose |
|------|---------|
| `users/admin.nix` | admin user: SSH keys, password, impermanence, HM stub |
| `users/lgo.nix` | lgo: SSH config, browsers, devtools, Noctalia, govim (Neovim); `users/lgo/cli.nix` the command line; `users/lgo/darktable.nix` darktablerc keys, LUT path, t3mujinpack and workflow styles |
| `users/sabine.nix` | sabine: impermanence, HM (her Noctalia bar is in `desktop/noctalia-hm.nix`) |
| `users/sgo.nix` | sgo: office user, mouse-driven Umbriel |
| `mail-accounts.nix` | `clanarchy.mail.accounts`: the **shared** mailbox password generator. Not fleet-wide — imported by exactly the three machines that need it, because a clan var reaches only machines whose configuration declares its generator, and two generators would prompt separately for the same password |
| `apps/default.nix` + `apps/*.nix` | `clanarchy.apps.*` bundles: communication, containers, desktop-tools, emulation, flatpak, gnome-core, graphics, media |

### Other

| File | Purpose |
|------|---------|
| `virtualisation.nix` | libvirt / qemu / podman shared setup |
| `caldav-sync.nix` | CalDAV sync helpers |
| `immich-upload.nix` | A watched darktable export folder pushed to Immich. Inert until enabled |
| `gaming-shortcuts.nix` | `clanarchy.gaming.{user,shortcuts}` (imported by `desktop/gamescope.nix`): declarative non-Steam entries merged into Steam's binary `shortcuts.vdf`, matching on name and leaving hand-added entries alone |
| `observability/zfs-ntfy.nix` | ZFS event notifications to ntfy |

## `service-modules/` — clan services

Registered in `clan.nix` under `modules."@clanarchy/<name>"` and referenced by
`module.name` in `inventory.instances`, which assigns roles and settings per
machine. Each has a `.md` readme beside it.

| Module | Purpose | Used by |
|---|---|---|
| `@clanarchy/machine-type` | Hardware archetype: `laptop` / `server` / `vm` / `rpi` | laptops (laptop), ernst (server), gerald (rpi) |
| `@clanarchy/yubikey` | Imports `modules/hardware/yubikey.nix` | miralda, jens |
| `@clanarchy/printing` | Imports `modules/hardware/printing.nix` | miralda, jens |
| `@clanarchy/software` | Per-user browser + mail app dispatch. The `librewolf` role installs extensions as an `ExtensionSettings` policy merged into the wrapped package — see `software.md` for why neither `/etc` policies nor `nixExtensions` work | all headful machines |
| `@clanarchy/local-ai` | The self-hosted LLM stack and OpenCode. Roles: `inference` (llama-swap + llama-server on ROCm), `models` (one attrset feeding both the fetcher and llama-swap), `speech`, `agent` (mneme, the household agent), `voice`, `imagegen`, `search` (SearXNG), `webui` (Open WebUI), `ollama` (miralda only), `opencode`. In-container consumers reach loopback-bound llama-swap through per-consumer point-to-point ULA legs. Full detail: `service-modules/local-ai.md` | ernst (most), miralda (ollama + opencode), jens (opencode) |
| `@clanarchy/haos` | Home Assistant OS as a KVM guest under a plain systemd unit. Per-machine settings: vCPUs, RAM/hugepages, the zvol, NICs (`bridged` with a host-side nftables bridge filter, or `p2p` /128 legs), USB passthrough by serial/port, and an optional metrics-token var. Full detail: `service-modules/haos.md` | ernst |
| `@clanarchy/monitoring` | `client`: node_exporter everywhere. `server`: Prometheus + Alertmanager + Grafana in one container. **Scrape targets are derived from `roles.client` membership**, so adding a machine to the role is the only step needed. Also four textfile collectors for properties no exporter reports | client: all five; server: ernst |

Plus stock clan services used verbatim: `sshd`, `zerotier`, `syncthing`, `wifi`.

## Clan vars

Secrets come from `clan.core.vars.generators.<name>`: `files.<name>` (with
`secret` and `neededFor`), optional `prompts.<name>`, and a `script` with
`runtimeInputs`. Outputs land in `vars/per-machine/<machine>/` or
`vars/shared/`. See [adding a module](../guides/adding-a-module.md) for the
three ways this has gone wrong.
