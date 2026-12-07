# The VPN guest (wg-qbittorrent)

qBittorrent, slskd and sldl run in a microVM on ernst
(`machines/ernst/microvms/wg-qbittorrent.nix`) whose only route out is a
WireGuard tunnel to IVPN, with an nftables killswitch: no tunnel, no traffic.
Downloads land on zdata through virtiofs (`/srv/media/torrents`,
`/srv/media/soulseek`), so hardlinks to the library work.

## Changing its vars: a deploy is not enough

The guest does not read `/run/secrets/…`. Its secrets are staged into
`/run/microvm-wg-qbittorrent-secrets/` by
`microvm-secrets-wg-qbittorrent.service`, which is `RemainAfterExit`: once it
has run, a deploy has no reason to run it again, and the VM is not restarted
either. A deploy that says `modifying secrets: vars/wg-qbittorrent/…` leaves
the guest on the old ones (measured 2026-10-04: six days on a stale endpoint).

After `clan vars generate ernst` and the deploy, on ernst as root:

```bash
systemctl restart microvm-secrets-wg-qbittorrent.service
grep -E '^(Address|DNS|Endpoint|MTU)' /run/microvm-wg-qbittorrent-secrets/wg0.conf   # changed?
systemctl restart microvm@wg-qbittorrent.service
```

This is also the whole procedure for a new IVPN key or a moved server.

## Expected, not faults

- A duplicate-tmpfiles warning for `/srv/media/torrents`: microvm.nix adds its
  own rule per share; ours sorts first and wins.
- `systemd-networkd-wait-online` failing in the guest when DHCP is slow: capped
  at 20 s on purpose; the services start anyway.
- qBittorrent with no incoming connections: IVPN dropped port forwarding in
  September 2023. Outgoing peers work.
- `microvm-virtiofsd@` restarting once at boot: `Restart=always`, 5 s, settles.

## When it does not work

| Symptom | Look at |
|---|---|
| `microvm@` will not start | `systemctl status microvm-secrets-wg-qbittorrent`: a `/no-such-path` means the vars were generated after the build. Deploy again. |
| Guest boots, tunnel never comes up | In the guest: `nft list set inet killswitch vpn_endpoint`. Empty means `vpn-killswitch-endpoint.service` did not run; the handshake is blocked, fail-closed. |
| Tunnel up, nothing resolves | The DNS server is routed out `eth0` and dropped (IVPN AntiTracker addresses must go through the tunnel). |
| Handshake fine, transfers stall | MTU: IVPN wants 1412; an empty prompt gave 1420. Regenerate the var. |
| Everything slow, slskd timing out | Loss *through* the tunnel: `ping -c 20 1.1.1.1` in the guest vs on the host. Guest-only loss means the guest overloads the tunnel; check qBittorrent's queueing (`Session\QueueingSystemEnabled`, see `wg-qbittorrent.nix`). `wg show` looks perfect throughout. |
| Reachable from ernst, not from a laptop | The UDM zone firewall rule: `Auto Allow Return Traffic`, and zone vs network as the source. |
| Everything unreachable, guest healthy | The firewall rule is missing or points at the wrong address; check the guest's DHCP reservation on the UDM. |

## Backing out

Nothing is one-way: deploying a config without the guest removes it, its tap
and its units. `/srv/state/qbittorrent` and the downloads stay on zdata.
