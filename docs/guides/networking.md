# Networking

How machines reach each other, and what to check when one does not answer.

## The three paths

| Path | What it is | Used for |
|---|---|---|
| **iroh** (`p2p-ssh-iroh`) | sshd behind a QUIC tunnel with NAT traversal and relays; dialled with the machine's ticket from `vars/` | `clan machines update`, `clan ssh`: tried first (priority 3000) |
| **ZeroTier** | private overlay, IPv6 `fd3e:…`, ernst is the controller | fallback for deploys (900); the service mesh: binary cache, remote builder, monitoring, Atuin, the `ernst-zt` alias |
| **LAN** | `skynet.lan` via Technitium | ernst only (`ernst.skynet.lan`, 10.0.50.10); the laptops have no LAN names |

`<machine>.local` (mDNS, Avahi with the reflector on, `modules/networking/mdns.nix`)
also works across networks over the ZeroTier interface.

ZeroTier addresses are never written into the repo: read
`vars/shared/zerotier-ip-<machine>-zerotier/ip/value`. The service is
`zerotierone`; the clan instance opens the firewall.

## Is it reachable?

From any laptop in the devShell:

```
clan network list               # the networks clan knows
clan network ping <machine>     # which path answers
clan ssh <machine>              # same path as a deploy
```

On the machine itself, when it sits on a foreign network:

```
systemctl is-active zerotierone        # active
ip -6 addr show altname zerotier       # a zt… interface with an fd3e: address
systemctl is-active p2p-ssh-iroh-iroh  # active: the iroh listener
```

Then deploy with `clan machines update <machine>`, or with an explicit
`--target-host root@<zt-ipv6>` if nothing else works.

## Troubleshooting

- **iroh: `No addressing information available`.** The target has no
  running listener yet (first deploy after adding the service). clan falls
  back to ZeroTier; the next deploy uses iroh.
- **ZeroTier up, no path.** Peer discovery takes 30–60 s. ZeroTier needs UDP;
  it falls back to a TCP relay, slowly. Peers need recent membership
  certificates from the controller, so a long ernst outage eventually cuts
  laptop↔laptop paths too.
- **`*.local` does not resolve.** If the `zt…` interface came up after
  Avahi, restart it: `sudo systemctl restart avahi-daemon`.
- **SSH auth fails.** That is the YubiKey, not the network: see
  [YubiKey](yubikey.md#ssh-signing-fails).
- **A new VLAN's gateway is silent** (tagged, interfaces up, no ARP reply).
  The UDM-Pro sets `arp_filter = 1`: it answers ARP only if it would route
  back to the sender out of the same bridge. A VPN peer or site-to-site route
  covering the subnet makes it decline silently (VLAN 80 in 2026-08: shadowed
  by a WireGuard route). On the UDM: `ip link show master br<N>`, then
  `tcpdump -i br<N> -n -e arp`, then **`ip route get <sender-ip>`**, the
  decisive one. A free VLAN ID is not a free subnet: check `ip route show`
  before allocating one.
