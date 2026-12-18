# Plasma Bigscreen on the TV

!!! success "Since 2026-12 Bigscreen runs natively — and it is the TV's desktop"

    Plasma Bigscreen is the `desktop` arm of the HTPC session wrapper
    (Steam's "Switch to Desktop" lands there, as it does on birte under
    Jovian). It is an ordinary arm
    (`modules/roles/htpc.nix`), started with Plasma Bigscreen's own session
    command, KWin pinned to the TV's card (`KWIN_DRM_DEVICES`). The Plasma
    side is `modules/desktop/plasma-bigscreen.nix`: plasma6 without SDDM, the
    QML modules Bigscreen's package lacks, DrKonqi defused, and Plasma's
    environment shed from the other sessions. It worked as a plain session on
    jens during the compositor trial (remote input from the phone included)
    before it went to ernst.

    **Everything below this box is the history of the nspawn container**,
    which never showed a picture — a container has no seat for KWin. The
    container module (`modules/desktop/bigscreen.nix`), the boot dispatcher
    and the flag file are gone.

`ernst` carries the `htpc` role, which offers three living-room modes —
the same three words birte's `steamos-session-select` takes — switchable at
runtime:

| Mode | What it is |
|------|------------|
| `gamescope` | Steam Big Picture — gaming mode |
| `kodi` | Kodi — media mode (the default) |
| `desktop` | Plasma Bigscreen, the TV shell (`bigscreen` and `plasma` are aliases) |

Until 2026-12 `desktop` was an Umbriel + Noctalia desktop and `bigscreen` a
fourth mode. Switch from the couch account, or from Steam ("Switch to
Desktop", the "Media Mode" tile), Kodi's Favourites ("Gaming Mode",
"Desktop") and Bigscreen's apps ("Return to Gaming Mode", "Return to Media
Mode") — the table is in the header of `modules/roles/htpc.nix`:

```bash
clanarchy-session-select gamescope    # or: kodi, desktop, logout
```

The choice is written to `/var/lib/clanarchy-session/current` and persists
across reboots; greetd's autologin runs the wrapper, which reads it.

---

## History: the nspawn container (2026-08 — 2026-12)

## The TV must be awake for the session to start

A TV that is switched off, or showing another input, drops HPD — its connector
reads `disconnected`, exactly like an unplugged cable. gamescope answers a card
with no connected output by failing backend creation and then segfaulting:

```
drm: opening DRM node '/dev/dri/card1'
drm:   HDMI-A-1 (disconnected)
drm: cannot find any connected connector!
Error drm: Failed to find a primary plane
Failed to create backend.
steam-gamescope: … Segmentation fault (core dumped)
```

So the session waits for a connected output on the GPU named by
`clanarchy.roles.htpc.display.gpuPciAddress` before starting a compositor, and
SDDM is configured with `Relogin=true` so a session that does end is retried
instead of leaving the greeter on screen. Between them: turn the TV on at any
point and Big Picture comes up; nothing needs a keyboard.

Check what the machine can see:

```bash
# on the machine (bash)
for c in /sys/class/drm/card*-*/; do
  printf '%s %s\n' "$(basename "$c")" "$(cat "$c/status")"
done
```

On ernst the TV is `card1-HDMI-A-1` (dGPU, `0000:03:00.0`) and the Comet KVM is
`card2-HDMI-A-2` (iGPU). If the TV shows `disconnected` while it is switched on,
that is a cable or input-selection problem, not a NixOS one — and the session
log says so:

```
clanarchy-session: no connected output on … — waiting for the TV
```

(in `/home/go/.local/share/sddm/wayland-session.log`).

## Why it cannot work

Two requirements are mutually exclusive, and a container can satisfy only one:

**Plasma 6.7 needs logind.** `startplasma-wayland` drives the entire session
through systemd *user* units — it starts `plasma-workspace-wayland.target` by
name rather than exec'ing kwin and plasmashell. There is no opt-out; 6.7.4 has
no `PLASMA_USE_SYSTEMD` / `KDE_NO_SYSTEMD_BOOT` knob (checked in the binary and
the libraries). `systemctl --user` needs `user@<uid>.service`, which needs
`user-runtime-dir@<uid>.service`, whose `systemd-user-runtime-dir` asks logind
for the user record and exits 1 without it.

**KWin needs logind gone.** It has no libseat backend and no seatless DRM path.
Given logind but no active *graphical* session it logs:

```
kwin_core: Could not determine the active graphical session
```

and creates zero outputs, which surfaces in every client as:

```
qt.qpa.wayland: There are no outputs - creating placeholder screen
```

A session that runs, holds no display, and draws nothing.

**A container cannot supply the seat.** Seat assignment is done by udev on the
host, and there is no VT inside a container for a graphical session to occupy.
So Plasma needs logind present and KWin needs it effectively absent.

### What was tried

Recorded so it isn't repeated:

| Attempt | Result |
|---|---|
| Bare nspawn proof-of-concept | KWin **did** create a `DrmOutput` on the TV — with no systemd, so neither logind nor Plasma's user units. This is what made the approach look feasible; it proved the compositor could take the card, not that the session could run. |
| Unit `PATH` + system profile | Fixed `plasma-bigscreen-common-env`, `envmanager`, `dbus-run-session` resolution. Necessary, not sufficient. |
| `services.desktopManager.plasma6.enable` in the container | Necessary — without it there were no Plasma user units and no kwin at all. Brought logind with it. |
| `KWIN_DRM_DEVICES` | Reaches kwin (verified via `/proc/<pid>/environ`). Not the problem. |
| Real `/dev/dri/card1` instead of the udev alias | No change. |
| Granting the denied iGPU render node | Cleared that error; output count stayed zero. A red herring. |
| `PAMName=login` | Creates a logind session, but a `pts` one PAM itself labels *"not a graphical session"*. KWin unmoved. |
| Suppressing logind | Breaks `user-runtime-dir`, so the session unit never starts. Strictly worse. Reverted. |

### Routes that would work

Three, none taken yet. The trade-offs are argued in
the *Un-parking Bigscreen* backlog entry,
which is the tracking record — this table is the short form.

| Route | What it buys | What it costs |
|---|---|---|
| **Plasma 6.7.4 on the host**, replacing 6.6.6 | A real seat and VT, satisfying both requirements at once | ernst's desktop tracks floating `nixpkgs-unstable` and diverges from the fleet |
| **A VM with the dGPU passed through** | Real seat, real VT, no fighting | VFIO binds the card exclusively, so ROCm/Ollama loses it whenever the TV session runs — the outcome `clan.nix` rejects |
| **Build only the shell out-of-tree**, against the stable KDE scope | Concedes nothing: nothing floats, nothing is VFIO-bound, no new flake input | Version skew — a 6.7-era shell patched to run on a 6.6.6 workspace — plus local compiles and out-of-tree code we own until 26.11 |

The third is the one to try first, because it is the only one that does not
require giving up an invariant. `pkgs/plasma-bigscreen.nix`, called via
`kdePackages.callPackage` so the whole 6.6.6 KDE scope already on the machine
resolves. Note what that route does **not** change: everything below about the
container, the GPU and the QML dependency still describes how a *container*
session works, and the third route does not use one — it puts the shell on the
host alongside the existing Plasma.

## Why Bigscreen is in a container

This is the question worth answering up front, because "just add
`kdePackages.plasma-bigscreen` to `environment.systemPackages`" is the obvious
move and it does not work.

Plasma Bigscreen is **not in nixpkgs 26.05** — the top-level attribute is a
throwing alias, and `kdePackages.plasma-bigscreen` does not exist. It appears
only on nixpkgs-unstable, at 6.7.4. The fleet's stable machines run Plasma
6.6.6, and the two generations cannot share one system for two reasons:

**1. The session entry point resolves through `PATH`.** The installed
`bin/plasma-bigscreen-wayland` is an unwrapped `/bin/sh` script. Only its
`--exit-with-session=` argument gets store-path substitution; the actual
compositor launch is a bare call:

```sh
startplasma-wayland --xwayland --libinput --exit-with-session=/nix/store/…-plasma-workspace-6.7.4/libexec/startplasma-waylandsession
```

On a 26.05 host, `startplasma-wayland` resolves to plasma-workspace **6.6.6**,
which is then handed Bigscreen's 6.7.4 shell and libplasma.

**2. The systemd user units collide — and this one has no workaround.** Both
generations ship units under identical names:

```
plasma-plasmashell.service   plasma-workspace-wayland.target
plasma-kcminit.service       plasma-krunner.service          …
```

`services.desktopManager.plasma6.enable` (pulled in by the HTPC role via
`modules/desktop/kde.nix`) registers 6.6.6's copies system-wide. 6.7.4's
`startplasma-wayland` starts those targets **by name**, so systemd hands it the
6.6.6 units and launches 6.6.6 binaries. Registering 6.7.4's units alongside
collides on the same names: one generation wins, the other breaks.

A `--prefix PATH` overlay fixes problem 1 and does nothing about problem 2.
**A machine can host Plasma 6.6.6 or 6.7.4, not both.** The container is the
smallest boundary that gives Bigscreen its own store view, its own systemd
user-unit namespace and its own `nixpkgs.pkgs`, while still sharing the host
kernel and GPU.

## How the container gets the GPU

Verified on ernst against the real RX 7900 XTX before the module was written:

- **DRM master crosses the nspawn boundary** — but only with a device-cgroup
  entry. Without `allowedDevices`, `open()` on the card node returns `EPERM`
  inside the container *even as root*, and KWin reports "No suitable DRM
  devices have been found".
- **KWin works because the container has no logind.** KWin has no libseat
  backend and no seatless DRM path. On the host it asks logind for the device
  and gets `EPERM` from any session without a seat. Inside the container
  logind is absent entirely, so KWin falls back to opening the node directly —
  which the cgroup now permits. Running a compositor in a container is easier
  than running one over SSH.
- **`/run/opengl-driver` must exist inside the container**, or gbm device
  creation fails. `hardware.graphics.enable` in the container config provides
  it.
- **There is no VT.** `/dev/tty0` does not exist inside an nspawn container and
  cannot be made to. For a dedicated TV appliance this costs nothing, but it
  does mean this session can never be one arm of a VT-switched multi-seat
  setup.
- **It runs unprivileged.** Verified as uid 1001 with only `video`, `input`
  and `render` supplementary groups: shaders compile on the AMD card and KWin
  holds a `DrmOutput` on the TV connector.

### The kdeconnect QML dependency

`kdeconnect-kde` is in the container's package list deliberately, and removing
it breaks the homescreen. Plasma Bigscreen 6.7.4 ships
`indicators/KdeConnect.qml` and `indicators/PairWindow.qml`, both of which
`import org.kde.kdeconnect`, but the package does not carry kdeconnect-kde in
its closure. Without it the homescreen fails with:

```
module "org.kde.kdeconnect" is not installed
```

The usual suggested fix — an overlay wrapping `plasma-bigscreen-wayland` with a
`QML2_IMPORT_PATH` prefix — targets the wrong process. That QML is loaded by
**plasmashell**, which renders the plasmoid, not by the launcher script. In a
full NixOS container the fix is just to put the package in the system
environment, which is where plasmashell looks. Re-check whether upstream has
fixed it with:

```bash
nix path-info -r <plasma-bigscreen> | grep -c kdeconnect
```

### Why the GPU is pinned by PCI address

ernst has two AMD GPUs. Until 2026-12-18 the card numbering was inverted
relative to PCI order (iGPU `card0` at `7b:00.0`); since the HBA slot move it
is:

```
pci-0000:03:00.0-card -> ../card1     # RX 7900 XTX  -> TV        (HDMI-A-1)
pci-0000:7a:00.0-card -> ../card2     # Granite Ridge iGPU -> KVM (HDMI-A-2)
```

Card numbering is enumeration order and can flip on a kernel bump. A flip
would put the TV session on the KVM's head and take the compute card away from
ROCm. So the module takes a PCI address and derives stable aliases from
`ENV{ID_PATH}`.

The aliases are **colon-free** (`/dev/clanarchy-bigscreen-card`) because
nspawn's `--bind=SRC:DST` parser tokenises on `:` and rejects source paths
carrying extra colons — so the natural `/dev/dri/by-path/pci-0000:03:00.0-card`
cannot be used as a bind source. This is the same wall
`machines/ernst/containers/jellyfin.nix` hit for the iGPU, solved the same way.

The dGPU is also the ROCm card, and that is a conflict. This page used to say
it was not — "a kwin session and ROCm workloads coexist fine, compute goes
through the render node, KMS through the card node". The node argument is true
and does not matter: the two compete for **VRAM**, not for device nodes.

On 2026-10-09 a model sized against an idle card left the gamescope session
unable to pin a framebuffer, and gamescope answers `ENOMEM` by calling
`abort()` — nine times in eleven minutes, relogged in each time. What keeps
them apart now is a VRAM reserve the evaluator enforces and a preempt unit that
reclaims the card as a session starts. A third mechanism — a 503 gate telling
background consumers to come back later — was removed three days after it
landed; it fixed the request rate without ever saving the bookmark. See
[the incident write-up](../incidents/ernst-card1-vram-starvation-2026-10-09.md).

## Enabling it on another machine

The module is machine-agnostic. Import `modules/desktop/bigscreen.nix` and set:

```nix
clanarchy.desktop.bigscreen = {
  enable = true;
  user   = "go";
  uid    = 1001;          # must match the host's — nspawn does not remap ids
  gid    = 100;
  gpu.pciAddress = "0000:03:00.0";
};
```

Find the PCI address with:

```bash
ls -l /dev/dri/by-path/     # map card/render nodes to PCI paths
lspci -nn | grep -i vga     # identify which card is which
```

On a machine that also carries the `htpc` role, set it through the role
instead (`clanarchy.roles.htpc.bigscreen.*`), which wires the couch user
through and teaches the session switcher about the third mode.

`extraPackages` come from the host's `pkgs` — the container and the host share
one nixpkgs now. (They once had to come from a separate `pkgs-unstable` set,
which no longer exists.)

## Home Assistant drives Kodi over its own leg

Kodi's HTTP control is on by default for this role
(`clanarchy.desktop.kodi.remoteControl.enable` opens 8080/9090 TCP and 9777 UDP). Home
Assistant reaches it over a point-to-point ULA pair, `kodi0` /
`fdca:fe96::`, **not** over `10.0.50.10`.

In the Kodi integration's config flow:

| Field | Value |
|---|---|
| Host | `fdca:fe96::1` |
| Port | `8080` |
| SSL | off |
| Username | `kodi` |
| Password | in `/home/go/.kodi/userdata/guisettings.xml` under `services.webserverpassword` |
| WebSocket port | `9090` |

**Do not use `10.0.50.10`.** It is the address the machine answers on from the
LAN, and it is the one that does not work from the hub: the container's route
to it is `via 10.0.90.1`, so the request leaves ernst, crosses the UDM-Pro and
lands on `Services → Internal`, which is Block All. The integration reports
only *"Failed to connect"*. From a LAN client the same request answers `401` in
under 2 ms, which is the quickest way to tell the firewall apart from Kodi
being down.

The password is **not declarative** — `guiSettings` pins three unrelated keys
and nothing about the web server, so this is one of the few values on ernst
that lives only on disk. Kodi stores it in plaintext.

!!! note "The integration goes unavailable when the TV is off"

    Kodi only runs while the session does, and the session waits for a
    connected output. That is the design, not a fault — see
    [The TV must be awake](#the-tv-must-be-awake-for-the-session-to-start).

## Troubleshooting

```bash
# on ernst (bash)
clanarchy-session-select desktop             # as go, or over SSH
journalctl -b _UID=$(id -u go) | tail        # the session's output, Plasma's included
readlink -f /dev/dri/clanarchy-tv            # should be the dGPU's card node
```

### The TV came up in Kodi when it should have been in Big Picture

That is the crash-loop breaker, not a setting that got lost. A session that
dies repeatedly — five unexpected starts within ten minutes — is demoted down
`crashLoop.fallbackChain`, which on ernst is `kodi` then `desktop`. Kodi is
first because it is measured cheaper on VRAM (326 MiB against Big Picture's
~1350), so it is the mode most likely to survive whatever killed the session.

What happened, and why:

```bash
# on ernst, as root (bash). The session's own output (greetd hands it to the journal; under SDDM,
# before 2026-12, it went to ~go/.local/share/sddm/wayland-session.log).
journalctl -b _UID=$(id -u go) | grep clanarchy-session

cat /run/clanarchy-session/breaker-note   # one line: when, which mode, how many
cat /var/lib/clanarchy-session/current    # where it landed
```

Verified on ernst 2026-10-12 by seeding four recent starts and restarting the
display manager; the fifth entry demoted `kodi` to `plasma` and wrote:

```
2026-10-12T09:17:47+02:00: kodi looped (5 starts), demoted to plasma
```

To undo it, switch deliberately — the switcher clears the counter as well as
setting the mode:

```bash
clanarchy-session-select gamescope
```

A reboot also clears it: the counter is on tmpfs precisely so that power
cycling is a fresh start.

**If the screen shows a message saying every fallback is exhausted**, the
session is deliberately holding rather than exiting — exiting is what the
display manager answers with another relogin, which is the loop being broken.
Nothing will change until someone intervenes. The usual cause is the card being
full; check it before switching back:

```bash
cat /sys/class/drm/card1/device/mem_info_vram_used   # against 24560 MiB total
curl -s localhost:11434/running                      # is a model resident?
systemctl status clanarchy-gpu-preempt.service       # did the reclaim run?
```
