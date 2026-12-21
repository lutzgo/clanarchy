# clanarchy

NixOS declarative configuration built on [clan-core](https://git.clan.lol/clan/clan-core), managing six machines:

| Machine | Hardware | Role |
|---------|----------|------|
| `miralda` | Framework 13 AMD | daily-driver laptop (Umbriel, YubiKey, lgo) |
| `jens` | Framework 12 Intel, convertible | second laptop, same desktop as miralda |
| `biene` | Lenovo laptop | Sabine's machine (Umbriel, mouse flavour + Noctalia) |
| `birte` | Steam Deck OLED (Galileo) | Steam Gaming Mode via Jovian-NixOS; Plasma Bigscreen as Desktop Mode, Kodi |
| `gerald` | CrowPi L with a Raspberry Pi 4 (aarch64) | lgo's tinkering and teaching box (Umbriel, GPIO/I²C/SPI, microcontrollers) |
| `ernst` | AM5/X870E homelab | NAS, VM host, GPU compute, ~20 containerised services; the living-room TV (Kodi, Steam, Plasma Bigscreen) |

**Stack:** ZFS or btrfs + impermanence · Umbriel + Noctalia on the laptops · Steam, Plasma Bigscreen and Kodi on the TV and the Deck · iroh + ZeroTier · YubiKey (OpenPGP for SSH, PIV for age) · clan vars.

Full docs: **[lutzgo.github.io/clanarchy](https://lutzgo.github.io/clanarchy)** (or `docs serve` locally).

---

## Working on this repo

Read **[AGENTS.md](AGENTS.md)** first: every convention (the `check` gate,
deploying with `clan machines update`, jj, where a feature goes, secrets) in
one short file. Claude Code and OpenCode read it too.

```
direnv allow          # or: nix develop
check                 # evaluate every machine; the gate before a deploy
```

The devShell's commands (`check`, `post-deploy`, `fmt`, `gendocs`,
`docs serve`, `push`, `unlock`, `nh`) are executables, so they work in
nushell. `push` is the git-side escape hatch: `~/.config/git` is a read-only
home-manager file, so it passes gh's credential helper with `-c`; `jj git
push` needs nothing extra. Once per machine: `gh auth login`.

---

## Bootstrap (first-time machine install)

New machines are installed by booting the Clan installer USB, then running `clan machines install <name>` from an existing clan machine. The installer uses the YubiKey pubkey embedded in `machines/miralda/yubikey_ed25519.pub` so no manual SSH-key setup is needed.

Full walkthrough: **[docs/guides/first-time-install.md](docs/guides/first-time-install.md)**.

---

## YubiKey usage

The YubiKey does **SSH** (GnuPG auth subkey) and **age decryption** (PIV
identity for clan vars) on miralda and jens. Setup and troubleshooting:
[docs/guides/yubikey.md](docs/guides/yubikey.md).

| Task | YubiKey? |
|------|----------|
| `clan machines update`, `clan ssh` | **Yes**: SSH, and decrypting secrets |
| `clan vars generate` / `fix` | **Yes**: decrypt and re-encrypt |
| Editing, `check`, `nix build` | No |
| `jj git push`, `gh` | No (GitHub token) |

`Permission denied (publickey)`: `gpg --card-status`, then `ssh-add -L`. If
that lists nothing, `gpgconf --kill gpg-agent` and `gpg --card-status` again.

---

## Architecture

Authoritative: **[docs/architecture/](docs/architecture/machines.md)** — the
machines, the modules and clan services, and the decisions whose reason is not
visible from the code. `docs/reference/` carries the generated `clanarchy.*`
option tables.

At a glance:

- `flake.nix` — inputs, devShell, flake `checks`, and clan machine composition (via `lib/mk-machine.nix`).
- `clan.nix` — clan-core metadata, nixpkgs overlays, and the clan-service inventory instances.
- `lib/mk-machine.nix` — `mkModuleArgs`, `commonBase`, `commonHeadful`.
- `modules/` — shared NixOS modules (hardware, roles, apps, desktop, users, disko and stylix bases).
- `service-modules/` — the `@clanarchy/*` clan services.
- `machines/<name>/` — per-machine configuration, disko, and extras.
- `vars/` — generated clan vars (encrypted in git; plaintext gitignored).
- `sops/` — sops age keys.

## Syncthing

`syncthing-home` (laptops' `~/Public`) and `syncthing-roms` (ernst ↔ birte) are
clan service instances in `clan.nix`. To add a machine, add it as a peer there,
then `clan vars generate <machine>` and deploy every peer. Peers find each
other over ZeroTier; no device-ID exchange.

---

## Secrets & threat model

This repository is **public**, and sops/clan-vars ciphertexts are committed to it. That is the intended design — the secrets are encrypted to age recipients (machine keys plus a YubiKey PIV identity), and only holders of those keys can decrypt them. Nothing here relies on the repo being hard to find.

What it does mean is that **git history retains every ciphertext forever**. Rewriting history does not help: the repo is public, so any old revision may already have been cloned, forked, or archived. So if a machine's age key is ever compromised, re-encrypting to a new set of recipients is **not sufficient** — an attacker holding the old key can decrypt every historical ciphertext it was ever a recipient of, including versions you have since "removed". Recovery requires rotating the *underlying* secrets themselves: wifi PSKs, user password hashes, syncthing keys, the ntfy topic URLs, and anything else under `vars/`. Treat deleting a secret from the working tree as tidying up, not as revocation.

---

## License

GNU General Public License v3.0 — see [LICENSE](LICENSE).
