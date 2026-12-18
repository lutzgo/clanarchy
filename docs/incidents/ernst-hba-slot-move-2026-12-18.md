# ernst — offline after the HBA slot move, 2026-12-18

## Summary

- **Machine:** ernst.
- **What changed:** after the [HBA overheating](ernst-freeze-hba-overheat-2026-12-04.md),
  the Broadcom SAS9305-16i moved from `PCIEX16(G5)_2` (CPU lanes) to the
  chipset slot `PCIEX16(G4)` (PCIe 4.0 x4) for airflow. The BIOS reset itself
  to defaults on that boot and spent a long time on memory training.
- **What broke:** ernst came up without network: no remote unlock, no ssh,
  and nothing on the UDM's VLAN 50. Jellyfin failed to start.
  Home Assistant stayed down because a USB stick is missing (see below).
- **Cause (MEASURED):** removing the card from the CPU slot shifted every
  chipset-side PCI bus number down by one. The names derived from the PCI path
  changed with it, and the repo matched interfaces and the iGPU by those names.
- **Data:** both pools `ONLINE`, no errors, all 6 + 2 disks present, SMART
  passed on all eight.
- **Down:** about 10:40 → 17:55 CET.

## What moved

| Device | Before | After |
|---|---|---|
| AQC113 10 GbE, the trunk, `a0:ad:9f:1c:9d:74` | `enp13s0` → `br0` | `enp12s0` → **`br-fritz`** |
| I226 2.5 GbE, to the FRITZ!Box, `a0:ad:9f:1e:c5:35` | `enp12s0` → `br-fritz` | `enp11s0` → nothing |
| Granite Ridge iGPU `1002:13c0` | `0000:7b:00.0`, `card0` | `0000:7a:00.0`, `card2` |
| USB controllers | `0f:00.0`, `11:00.0`, `79:00.0`, `7b:00.{3,4}`, `7c:00.0` | each one bus lower; the USB bus *numbers* stayed the same |
| RX 7900 XTX `1002:744c` | `0000:03:00.0`, `card1` | unchanged: it is on CPU lanes |

The trunk NIC took the name the repo gives the FRITZ!Box port, so networkd put
it into `br-fritz`, without an address and without VLAN 50. `br0` had no
physical port, so ernst answered nothing on VLAN 50. The UDM still saw
`a0:ad:9f:1c:9d:74` in its FDB, and UniFi briefly showed ernst "connected" on
switch port 6 even though no traffic came back. That made a swapped cable look
plausible for a while.

The Jellyfin udev rule matched `ID_PATH=pci-0000:7b:00.0`. That path no longer
existed, so `/dev/jellyfin-igpu-render` was never created and
`container@jellyfin` failed.

## Timeline (CET)

| Time | Event |
|---|---|
| ~10:40 | Last boot in the old slot ends. Card moved; the BIOS resets to defaults and retrains memory. |
| 11:59 → 17:36 | Several boots with BIOS changes. No network on any of them; the TV shows the boot menu and Linux, while the BIOS only shows on the iGPU HDMI (Primary Video = IGFX). |
| ~17:50 | Console via `systemd.unit=multi-user.target`: `ip -br link` / `bridge link` show the swapped names. |
| ~17:55 | The NICs are renamed back by hand (`ip link set … name`, `networkctl reconfigure`); 10.0.50.10 and ssh return. |
| 18:04 | #699 (NIC names by MAC, Jellyfin iGPU by PCI ID) and #700 (boot menu 15 s) deployed. The switch dropped the network as predicted (exit 101). |
| 18:07–18:08 | Reboot: initrd ssh on port 2222 via `trunk0`, `unlock`, stage 2 up. `trunk0` → `br0`, `fritzlan0` → `br-fritz`, Jellyfin up, `post-deploy-check` clean. |

## Changes

- [#699](https://github.com/lutzgo/clanarchy/pull/699): the NICs are named by
  permanent MAC through `.link` files in stage 2 **and** the initrd, as
  `trunk0` and `fritzlan0`. These names are outside udev's `enp*` namespace.
  The Jellyfin rule matches the iGPU by `ATTRS{vendor}/ATTRS{device}`
  (`1002:13c0`), which survives a renumbering.
- [#700](https://github.com/lutzgo/clanarchy/pull/700): the systemd-boot menu
  waits 15 s, enough time to press `e` once the TV behind the soundbar has
  synced.
- [ernst BIOS settings](../runbooks/ernst-bios-settings.md): what has to be
  set again after a CMOS reset.

## Lessons

- **A card move renumbers the chipset buses.** Anything that names hardware by
  PCI path breaks: `enpXsY`, `ID_PATH`, `/dev/dri/by-path`. Match on MAC or on
  vendor:device instead. `display.gpuPciAddress = "0000:03:00.0"` (the dGPU) is
  still a path, and is safe only while the dGPU stays on CPU lanes.
- **A BIOS reset changes the console.** With Primary Video at its default
  (PCIE) or set to IGFX, the BIOS and the early console appear on different
  heads. Once amdgpu loads, the text console moves to the first DRM device,
  the dGPU, so the TV shows Linux but never the ASUS logo.
- **A kernel parameter edited at the boot menu must be confirmed with Enter.**
  Two attempts (`ifname=`, `systemd.unit=`) silently did nothing because the
  edit never reached the kernel. `cat /proc/cmdline` settles it.

## USB devices missing since the move (open)

MEASURED from sysfs port states and the kernel log. The cables are believed
to be plugged in:

| Device | Before the move | Now |
|---|---|---|
| ZBT-2 Zigbee `1CDBD45E613C` | `3-2` | `9-2`, works |
| ZBT-2 Thread `DCB4D90E9BD0` | `3-3` | **not seen** |
| Comet KVM `Glinet Composite Device` | `5-2` | **not seen** |
| unknown device | — | `1-3`, port state `default`: electrically present, never gets an address (`error -110/-71`, every boot since 13:12) |

Every port on USB buses 3 and 5 reports `not attached`. Both controllers
enumerate normally: bus 3 is the chipset's `10:00.0` (not behind the HBA's
slot), bus 5 is the ASMedia `78:00.0`. Whether those ports lost power, or the
cables went into other ports during the work, is not known.

- `haos-hass` refuses to start without the Thread stick, so Home Assistant is
  down. The sticks are matched by serial, so any working port will do.
- The Comet KVM shows black. Its HDMI input, the iGPU's `HDMI-A-2`, was in use
  by another monitor at the time.

## Measured after the fix

- HBA: Gen3 x4 (LnkCap Gen3 x8, so the slot is the limit, as expected), ROC
  73 °C idle, 0 IOC resets. Scrub temperature: see the
  [overheating incident](ernst-freeze-hba-overheat-2026-12-04.md#still-open).
- dGPU Gen4 x16, ReBAR 32 GB. IOMMU, `kvm_amd` and `sp5100_tco` loaded.
  WoL `g`.
- **Memory runs at 3600 MT/s** (DIMMs rated 5600). That is probably the
  default after the reset. The speed before it was not recorded.
- AQC113 at Gen3 x2 (it can do Gen4). Whether it was the same before is not
  known.
