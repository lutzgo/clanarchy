# Clanarchy

**Clanarchy** is a NixOS declarative configuration built on [clan-core](https://git.clan.lol/clan/clan-core), managing six machines under one clan.

## Stack

| Layer | Technology |
|-------|------------|
| Desktop (laptops) | Umbriel + Noctalia: keyboard flavour (miralda, jens), mouse (biene) |
| TV and Deck | Steam (gamescope), Plasma Bigscreen, Kodi (ernst's TV, birte) |
| Greeter | noctalia-greeter (laptops, ernst); birte boots into Gaming Mode (Jovian) |
| Secrets | clan vars |
| Disk | btrfs on LUKS (miralda, jens, birte, gerald), ZFS (biene, ernst); systemd-boot, the Pi firmware on gerald |
| Root persistence | impermanence: the root (and home) roll back on every boot |
| Networking | iroh for deploys, ZeroTier mesh, `<machine>.goclan.org` |
| Hardware auth | YubiKey: OpenPGP for SSH, PIV for age (miralda, jens) |

## Machines

| Machine | Hardware | Role | Desktop |
|---------|----------|------|---------|
| `miralda` | Framework 13 AMD | Daily driver (lgo) | Umbriel + Noctalia |
| `jens` | Framework 12 Intel (convertible) | Portable daily driver (lgo) | Umbriel + Noctalia |
| `biene` | Lenovo laptop | Sabine's machine | Umbriel (mouse) + Noctalia |
| `birte` | Steam Deck OLED | Handheld gaming | Steam Gaming Mode (Jovian), Plasma Bigscreen, Kodi |
| `gerald` | CrowPi L, Raspberry Pi 4 (aarch64) | Tinkering and teaching (lgo) | Umbriel + Noctalia |
| `ernst` | AM5 / X870E homelab | NAS, VM host, GPU compute, ~20 services | the living-room TV: Kodi, Steam, Plasma Bigscreen |

## Navigation

- **Invariants / Standing notes / Ledger** — what a change must design around, the hazards that live in files you will edit for another reason, and the temporary network shims
- **History** — one row per milestone: what it was, whether it landed, which PRs to read
- **Architecture** — the machines, the modules, and the decisions whose reason is not visible from the code
- **Guides** — how to do a thing: deploy, install a machine, add a module, the YubiKey, each service
- **Reference** — generated tables of all `clanarchy.*` NixOS options

## Developing

See [AGENTS.md](https://github.com/lutzgo/clanarchy/blob/main/AGENTS.md) for the conventions.

```
direnv allow                       # or: nix develop
check                              # evaluate every machine
clan machines update <machine>     # deploy; no wrapper
clan ssh <machine>                 # the same path a deploy takes
gendocs                            # regenerate docs/reference/
docs serve                         # this site, locally
```
