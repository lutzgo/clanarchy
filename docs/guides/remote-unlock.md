# Remote unlock

When ernst boots, stage 1 waits at a `systemd-ask-password` prompt for the
zroot passphrase. With `clanarchy.initrdSsh.enable = true`
(`machines/ernst/networking.nix`), a minimal sshd listens on port 2222 in that
window, so the passphrase can be typed from a laptop. zdata unlocks itself
from a keyfile on zroot, so zroot is the only passphrase. Works since
2026-11-25.

## Unlock

```
unlock          # = unlock ernst; any shell, on lgo's laptops and in the devShell
```

`unlock <machine>` polls the ssh alias `<machine>-initrd` until stage 1
answers, then shows `Password:`. Type the passphrase; the command exits and
the machine boots on. Only ernst has an initrd alias today
(`modules/users/lgo.nix`). It carries `Port 2222` and
`HostKeyAlias ernst-initrd`; **a bare `10.0.50.10` dials port 22, where
nothing listens in stage 1** (`port 22` in the error is the tell).

Without DNS, give the address with the port and alias:

```
ssh -tt -p 2222 -o HostKeyAlias=ernst-initrd -o ConnectTimeout=2 root@10.0.50.10 systemd-tty-ask-password-agent --query
```

If ssh drops you into the initrd's bash (`-bash-5.3#`) instead of the prompt,
run `systemd-tty-ask-password-agent --query` there.

Afterwards: `ssh root@ernst.skynet.lan zpool status` (zroot and zdata ONLINE).

## What to expect

- **The window opens about a minute after reset and does not time out.**
  Firmware POST is ~37 s; the window closes only when the passphrase is
  accepted. No connection after two minutes means something is wrong.
- **Console or remote, never both.** Typing the passphrase at the console
  ends the window at once (stage 1 hands off and its sshd dies). To unlock
  remotely, leave the console alone.
- **Errors while waiting:** `Connection timed out` is the running system's
  firewall (normal until it has shut down); `No route to host` is mid-POST;
  `Connection refused` for more than a minute is worth investigating.
- **Stage 1 answers from br0's MAC** (`clanarchy.initrdSsh.macAddress`), so
  the UDM's neighbour entry for 10.0.50.10 is right in both stages. Before
  2026-11-24 it answered from the NIC's own MAC and no connection arrived.
- **The switch port must keep VLAN 50 (Servers) untagged.** Stage 1 uses the
  raw `enp13s0`, not `br0`; a pure tagged trunk kills this channel. See the
  [VLAN bridge cutover runbook](../runbooks/ernst-vlan-bridge-cutover.md).
- A boot that never reaches stage 2 leaves no journal, but `zpool history`
  shows the zroot import: a zroot import with no zdata import after it is a
  boot that stopped at the prompt.

## When it does not connect

Both ends can be made to log:

- **Server:** set `clanarchy.initrdSsh.debug = true;`, deploy, reboot. Stage-1
  sshd logs `Connection from …` before authentication, and a oneshot dumps
  addresses, routes and neighbours. Read it after the boot with
  `ssh root@ernst.skynet.lan "journalctl -b 0 --grep 'sshd|clanarchy-initrd-netdebug'"`,
  then set it back to `false` (with `false` the option changes nothing).
- **Client:** one verbose try:
  `ssh -vvv -tt -o ConnectTimeout=2 ernst-initrd systemd-tty-ask-password-agent --query`

| `-vvv` stops at | Meaning |
|---|---|
| `Connecting to … port 2222`, then timeout | packets do not arrive: address, VLAN, ARP |
| `Connection refused` | address live, nothing on 2222 |
| `Remote protocol version`, then fails | network fine; host key or auth |
| `Host key verification failed` | first time: accept the initrd key |

## One-time setup

The initrd host key lives on `/persist` and is packed into the initrd. On
ernst, as root:

```bash
umask 077
mkdir -p /persist/etc/secrets/initrd
ssh-keygen -t ed25519 -N "" -C "ernst initrd" -f /persist/etc/secrets/initrd/ssh_host_ed25519_key
```

Then `clan machines update ernst` and reboot. The first `unlock` asks to trust
`ernst-initrd`; compare with `ssh-keygen -lf
/persist/etc/secrets/initrd/ssh_host_ed25519_key` on ernst. "REMOTE HOST
IDENTIFICATION HAS CHANGED" for `ernst-initrd` means the key was regenerated:
remove the old entry from `~/.ssh/known_hosts` and verify again.

To switch it off: `clanarchy.initrdSsh.enable = false;` and deploy; the next
boot asks at the console only.
