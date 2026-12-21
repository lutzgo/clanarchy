# Machines

Six machines. Each `clan.machines.<name>` block in `flake.nix` reads as a
per-machine feature list: module args, the shared imports from
`lib/mk-machine.nix`, then the machine's own files.

| Machine | Hardware | Root | Desktop | Notes |
|---|---|---|---|---|
| `miralda` | Framework 13 AMD | btrfs + impermanence, LUKS | Umbriel (keyboard) + noctalia-greeter + Steam (gamescope) session | lgo's daily driver. YubiKey PIV for age. Gruvbox Light Hard — the only light palette in the fleet. |
| `jens` | Framework 12 Intel, convertible | btrfs + impermanence, LUKS | Umbriel (keyboard) + noctalia-greeter + Steam (gamescope) session | Deliberately the same machine as miralda from the user's side. Differences are hardware (Intel, 1920×1200, `clanarchy.hardware.convertible.enable`) and the palette (Selenized Black). No local model — Intel iGPU, so ROCm does not apply. |
| `biene` | Lenovo laptop | ZFS + impermanence, unencrypted | Umbriel (mouse) + noctalia-greeter + Noctalia | Sabine's machine. Lid close → power off, by preference. |
| `birte` | Steam Deck OLED (Galileo) | btrfs + impermanence, unencrypted | Jovian Steam Gaming Mode; Umbriel (touch) + Noctalia via SDDM | btrfs because Jovian's Valve kernel must not be gated by out-of-tree OpenZFS. The only machine in the fleet that hibernates, for the same reason. |
| `gerald` | CrowPi L (Elecrow) with a Raspberry Pi 5, 11.6" HDMI panel, keyboard | btrfs + impermanence, LUKS, on the microSD card | Umbriel (keyboard) + noctalia-greeter | lgo's tinkering and teaching box. The only aarch64 machine: nixos-raspberrypi for kernel, firmware and boot; built by ernst under QEMU emulation. No Steam, Chrome or Edge (x86-only). |
| `ernst` | AM5 / X870E homelab | ZFS + impermanence; mirrored encrypted `zroot` + raidz1 encrypted `zdata` | headless, plus an HTPC session on the TV: Kodi, Steam (gamescope), Plasma Bigscreen as the desktop | NAS + VM host + GPU compute. Two machine-type roles: `server` and `htpc`. ~20 containerised services. |

---

## `machines/miralda/`

| File | Purpose |
|------|---------|
| `configuration.nix` | Hostname, timezone, ZFS/systemd-boot, SSH daemon, per-user overrides |
| `disko.nix` | Thin wrapper over `modules/disko/base.nix` — NVMe device path, encryption on |
| `home-modules/browsers.nix` | HM: the four-browser stack. **Shared despite the path** — `modules/users/lgo.nix` imports it, so jens gets it too. Its header carries the table of which extension mechanism each browser admits, and why each is the only one that works |
| `home-modules/console-desktop.nix` | HM: TTY / console-only fallback session for `lgo` |
| `yubikey_ed25519.pub`, `yubikey_rsa.pub`, `clanarchy_admin.pub` | Committed SSH pubkeys used across the clan |
| `facter.json` | nixos-facter hardware fingerprint |

Theme and wallpapers are shared with jens (`modules/themes/`,
`modules/wallpapers/nix-anarchy.nix`); the palette itself is one word in
`configuration.nix` (`clanarchy.theme`).

## `machines/jens/`

| File | Purpose |
|------|---------|
| `configuration.nix` | Hostname, timezone, Intel CPU/GPU, convertible + ZSA hardware, apps, syncthing user |
| `disko.nix` | `modules/disko/base.nix` — NVMe path, encryption on, no swap |
| `facter.json` | nixos-facter hardware fingerprint |

## `machines/biene/`

| File | Purpose |
|------|---------|
| `configuration.nix` | Hostname, timezone, ZFS/systemd-boot, SSH daemon, Syncthing user override |
| `disko.nix` | `modules/disko/base.nix` — unencrypted pool, 8G plain swap (memory pressure only) |
| `stylix.nix` | Catppuccin Mocha; imports `modules/stylix-base.nix` |
| `wallpapers.nix` | Nix-Anarchy SVG rendered at native 1366×768; seeds `~/Pictures/Wallpapers/` and pins Noctalia's `wallpapers.json` |
| `facter.json` | nixos-facter hardware fingerprint |

biene keeps its own `stylix.nix` because it generates its wallpaper at a
machine-native resolution, not because of the palette. birte had one too
(Catppuccin Mocha) until 2026-11-04; deck's Desktop Mode now shares lgo's
desktop, so birte takes `modules/themes` (rose-pine) and the nix-anarchy
wallpapers like jens and miralda.

## `machines/birte/`

| File | Purpose |
|------|---------|
| `configuration.nix` | Hostname, timezone, btrfs/systemd-boot (`clanarchy.rootfs = "btrfs"`), SSH daemon, Steam Deck power/hardware tweaks |
| `disko.nix` | `modules/disko/btrfs.nix` — btrfs, unencrypted, 16G plain swap for hybrid-sleep, `@games` subvol at `/games` |
| `jovian.nix` | Jovian-NixOS wiring: Steam Gaming Mode, gamescope-session, `deck` user |
| `deck.nix` | Deck user config + HM stylix; persist set (incl. `.var/app` for Flatpak) and the `/games` tmpfiles rules |
| `romm-esde-bridge.nix` | Publishes RomM's ES-DE export into the layout ES-DE actually reads |

## `machines/gerald/`

| File | Purpose |
|------|---------|
| `configuration.nix` | Hostname, aarch64, nixos-raspberrypi's `kernel` bootloader, the vendor kernel from that flake's own (cached) package set, lgo's desktop composed without `lgoWorkstation` (whose Steam/ZSA/tablet parts are x86-only) |
| `disko.nix` | `modules/disko/btrfs.nix` on `/dev/mmcblk0`, LUKS, no swap; the FAT partition at `/boot/firmware`, where the Pi firmware, `config.txt` and every generation's kernel live |
| `tinkering.nix` | `config.txt` (I²C, SPI, 1-Wire), the header groups, and the tools: Thonny, Arduino 1.8 + CLI, PlatformIO, esptool/mpremote, i2c-tools, libgpiod, sigrok, rpicam-apps, a Python with gpiozero/rpi-lgpio/speech |

Three things that bite:

- **The kernel comes from `inputs.nixos-raspberrypi.packages.aarch64-linux`, not
  `pkgs`.** The flake does not follow our nixpkgs, so its cachix holds the kernel
  built against *its* pin; through its overlay on our `pkgs` it is a cache miss
  and hours of emulated build. The same goes for `rpicam-apps` — and never
  `pkgs.rpi.*`, which carries the flake's global overlay and is not cached.
- **Building it needs ernst.** aarch64 derivations go to ernst
  (`boot.binfmt.emulatedSystems`, `modules/nix-remote-builder.nix`); with ernst
  unreachable a deploy fails with `required system … aarch64-linux`.
- **The ESP is not at `/boot`.** systemd-boot is off; `modules/base.nix` sets it
  with `mkDefault` for this machine's sake.

## `machines/ernst/`

| File | Purpose |
|------|---------|
| `configuration.nix` | Hostname, timezone, ZFS/systemd-boot, SSH daemon |
| `disko.nix` | Hand-written multi-disk: mirrored encrypted `zroot` (2× 960 GB SAS SSD) + raidz1 encrypted `zdata` (6× 15.36 TB). Does **not** use `modules/disko/base.nix` |
| `hardware-configuration.nix` | Bootloader + kernel modules for the AM5 / X870E board |
| `networking.nix` | VLAN-filtering `br0`, the trunk, the VLAN map, and the two attachment patterns six container files cite as "pattern A". Carries the assertions that check `allocations.nix` against the live configuration |
| `allocations.nix` | The MAC / address / veth / uid registry — **data, checked by those assertions**, not a comment table. `nextFree` is computed |
| `htpc.nix` | The `go` couch user (deliberately **not** in `wheel`) + its password generator, and the one set of HDMI/audio facts the HTPC role needs |
| `courses.nix` | The Courses Jellyfin library + `course-import`. A separate library because Jellyfin's metadata providers are a **per-library** setting, and a sibling of `tvshows/` so Sonarr's root scan does not list every course as unmapped |
| `courses/*.json` | One manifest per course. `slug` is **the download filename stem and nothing else** — it is not reliably the URL slug |
| `yt-audio.nix`, `yt-audio-import.sh` | `yt-audio-import`: unlisted YouTube playlists → audio into Audiobookshelf (`library/`, `kinder/`) and Navidrome (`music/_youtube/`), daily; `add-book` turns a whole playlist into one book. The playlist links live on ernst in `/srv/state/yt-audio/{playlists,books}`, not here — the repo is public. See `docs/guides/youtube.md` |
| `mediathek-get.py` | Body of `mediathek-get` (in `containers/arr/mediathek-get.nix`): Mediathek episodes that MediathekArr misses or would file under the wrong number, picked from a list with a suggested episode and imported into Sonarr. Runs inside container@arr for Sonarr's API key. See `docs/guides/mediathek.md` |
| `disc-rip.nix`, `disc-rip.sh` | `disc-rip`: closing the tray on a CD/DVD/BD starts `disc-rip@sr0`, which rips it into Navidrome (via `music-publish`), Audiobookshelf or the movie library, per a queue in `/srv/state/disc-rip`. MakeMKV is unfree and is allowed in `modules/roles/htpc.nix`. See `docs/guides/disc-ripping.md` |
| `fleet-prebuild.nix`, `fleet-prebuild.sh` | `clanarchy-fleet-prebuild`, every 30 min: for `main` and the newest `chore/flake-update-*` branch, when the commit is new, builds every machine's toplevel from `github:lutzgo/clanarchy/<sha>` and pins it under `/srv/state/fleet-prebuild/roots`, so Harmonia (`modules/nix-cache.nix`) serves it before anyone deploys. ntfy on the ZFS topic: pass/fail for the update branch, failures only for main. `clanarchy-fleet-prebuild status` / `--force` / `--only <machine>` |
| `course-import.sh`, `rom-import.sh` | Bodies of `course-import` / `rom-import`. Not standalone: the Nix file prepends the uid/gid/path constants, so the tool cannot drift from the deployment |
| `microvms/wg-qbittorrent.nix` | The microvm tier's only occupant: qBittorrent + slskd behind a commercial WireGuard VPN with an nftables killswitch |
| `containers/*.nix` | One file per service — see below |
| `containers/pkgs/*.nix` | Hand-rolled derivations for things absent from nixpkgs |

### Hardware layout on ernst

Board: ASUS ProArt X870E-Creator WIFI. BIOS settings to restore after a reset:
[ernst BIOS settings](../runbooks/ernst-bios-settings.md).

| Device | Slot / bus | Link (MEASURED 2026-12-18) | Named in the repo by |
|---|---|---|---|
| RX 7900 XTX (`1002:744c`) | CPU x16, `0000:03:00.0` | Gen4 x16 | PCI address (`display.gpuPciAddress`): stable only while it stays on CPU lanes |
| Granite Ridge iGPU (`1002:13c0`) | `0000:7a:00.0` | — | vendor:device (Jellyfin udev rule) |
| SAS9305-16i HBA (zroot + zdata) | `PCIEX16(G4)`, chipset PCIe 4.0 x4, `0000:09:00.0`; since 2026-12-18, before that `PCIEX16(G5)_2` | Gen3 x4 (card: Gen3 x8) | — (disks by `wwn-*`) |
| AQC113 10 GbE, trunk to USW port 6 | onboard, chipset | Gen3 x2 | permanent MAC → `trunk0` |
| I226 2.5 GbE, to the FRITZ!Box | onboard, chipset | Gen2 x1 | permanent MAC → `fritzlan0` |
| ZBT-2 Zigbee / Thread sticks | USB, any port | — | serial (`@clanarchy/haos` USB passthrough) |

Moving a card between a CPU slot and a chipset slot renumbers every
chipset-side bus. Never pin anything on the chipset by PCI path. See the
[slot-move incident](../incidents/ernst-hba-slot-move-2026-12-18.md).

### Service tiers on ernst

Chosen by trust and workload, and a service does not move down a tier for
convenience:

- **microvm** (own kernel) — internet-facing, killswitch-carrying. One occupant.
- **appliance VM** (own kernel, not NixOS) — `@clanarchy/haos`: Home Assistant OS,
  because add-ons need its Supervisor. The repo owns the VM's shell (disk, NICs,
  USB, bridge filter); the guest owns itself. See `service-modules/haos.md`.
- **systemd-nspawn** (shared kernel, real NixOS view) — trusted, storage-heavy.
  The default: used wherever a first-class NixOS module exists.
- **podman** — escape hatch for upstreams that ship only an OCI image.

### `machines/ernst/containers/`

Each file's own header carries its full reasoning — tier, exposure, uid, and
what was rejected. One line each here:

| File | Tier | Service |
|---|---|---|
| `traefik.nix` | nspawn | Reverse proxy on its own L2 identity, so every consumer VLAN collapses to one permanent firewall rule. Owns the router set and the `withWan` guards |
| `crowdsec.nix` | — | Log-driven detection + nftables remediation **inside Traefik's netns** — the only place that sees the pre-DNAT source of a WAN request. Co-defines `containers.traefik` |
| `authelia.nix` | nspawn | Identity provider: forward-auth, plus OIDC for the apps that can use it |
| `ingress-policy.nix` | data | Not a module — a plain function imported by both `traefik.nix` and `authelia.nix`, classifying every hostname. `withWan` throws at eval if a router disagrees with it |
| `arr/` | nspawn | ~18 services in one namespace: sonarr, radarr, prowlarr, bazarr, lidarr, jellyseerr, audiobookshelf, komga, navidrome, recyclarr and the helper daemons |
| `homepage.nix` | — | The service index. Co-defines `containers.arr` |
| `jellyfin.nix` | nspawn | Media server, on its own veth since M2b |
| `tvheadend.nix` | nspawn | SAT>IP client against the FRITZ!Box's DVB-C tuners; publishes M3U + XMLTV |
| `immich.nix` | nspawn | Photo library. Owns `zdata/photos`; declares `photo-import` |
| `nextcloud.nix` | nspawn | File sync / CalDAV / CardDAV. Owns `zdata/nextcloud` |
| `miniflux.nix` | nspawn | Feed reader. Public behind forward-auth **and** OIDC, so no native RSS client can ever reach the name again |
| `karakeep.nix` | nspawn | Bookmarks, page archives, search; the Floccus backend for both laptops. Auto-tags against the model already resident on ernst |
| `paperless.nix` | nspawn | Household document archive. Owns `zdata/docs`. Two ingest doors (the phone app's API, and a writable Nextcloud folder that *is* the consumption directory) |
| `mail.nix` | nspawn | SMTP + IMAP for `@goclan.org`. **The only service that does not ride Traefik** — `:25` has no SNI — so it gets UDM-Pro DNATs, is not in `ingress-policy.nix`, and is the one container that does not pin Technitium |
| `tubesync.nix` | podman | YouTube archiving. The tier's first occupant, so it is where podman itself is enabled |
| `storyteller.nix` | podman | Ebook/audiobook alignment |
| `cwa.nix` | podman | Calibre-Web-Automated: OPDS, the Kobo endpoint, KOReader sync. `pkgs.calibre-web` is a *different* codebase without any of those |
| `teddycloud.nix` | podman | Local server for the CC3200 Toniebox. The box reaches `10.0.90.33:443` directly (mutual TLS, not via Traefik); only the web UI rides Traefik |
| `romm.nix` | nspawn | ROM library manager (`services.romm`, PostgreSQL by peer auth, nginx on :8080); masters `zdata/roms`, which Syncthing replicates to birte. podman with MariaDB until 2026-12 |

Containers are also declared from clan services: `monitoring` (in
`service-modules/monitoring.nix`), `openwebui` and `searxng` (in
`service-modules/local-ai.nix`).

Home Assistant is not in this table: it is the HAOS guest `haos-hass`, from the
`haos` instance in `clan.nix` (`service-modules/haos.nix`). It keeps the old
container's MACs (VLAN 90 and the VLAN 20 discovery leg), its `ai3`/`kodi0`
point-to-point legs as taps, and gets both ZBT-2 radios and one Bluetooth dongle
by USB passthrough. Music Assistant runs inside it as an app (it was the `mass`
nspawn container).

### Allocation

New services claim a sequence number, a MAC, an address and possibly a uid from
the registry in `machines/ernst/allocations.nix`. Three things that bite:

- **Container names cap at 12 characters** — `vb-<name>` hits IFNAMSIZ and fails
  at container *start*, not at eval. Hence `mail`, `mass` (and `hass`, now a VM).
- **Check nixpkgs' `ids.nix` before taking a number from the 3000 block.**
  `paperless`=315, `postgres`=71 (and formerly `hass`=286) are static upstream; pinning a
  3000-block number on top is an eval conflict, and NEXT FREE must *not* advance.
- **A veth name is a host-global allocation.** M19 and M27 both picked `ai0` and
  Open WebUI silently lost its leg for five days. There is now an assertion.
