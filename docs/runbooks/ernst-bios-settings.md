# ernst — BIOS settings after a CMOS reset

ernst is an ASUS ProArt X870E-Creator WIFI, BIOS 1203. A card move, a CMOS
clear or a failed memory training puts the BIOS back to defaults, and some of
those defaults break things the repo relies on. This page lists what to set
again.

Page numbers refer to the ASUS **AMD 800 Series BIOS manual (E25269)**. The
board manual is E28680.

!!! tip "Save it as a profile"
    Once everything is set, save it under **Tool → ASUS User Profile** (p111)
    as `ernst`. A later reset is then one load, not this list. The profile
    lives in the BIOS flash, so a BIOS update deletes it.

## Settings

| Setting | Where (E25269) | Value | Why |
|---|---|---|---|
| Memory Context Restore | Ai Tweaker → DRAM Timing Control (p28) | Enabled | Without it, every boot retrains 4 × 64 GB, which takes minutes. |
| Restore AC Power Loss | Advanced → APM Configuration (p53) | Power On | ernst comes back after a power cut and waits at remote unlock. |
| Power On By PCI-E | Advanced → APM Configuration (p53) | Enabled | Wake-on-LAN on the trunk NIC. |
| Primary Video | Advanced → NB Configuration (p56) | IGFX Video | BIOS and boot menu on the iGPU's HDMI (Comet KVM). The TV gets Linux once amdgpu loads. |
| Integrated Graphics | Advanced → NB Configuration (p56) | Force | Keeps the iGPU on with a dGPU present. It is Jellyfin's VAAPI device and the KVM's head. |
| IOMMU | Advanced → AMD CBS (p57) | Enabled | libvirt (HAOS) and `amd_iommu=on`. |
| Fast Boot | Boot → Boot Configuration (p107) | Disabled | Leaves time to enter the BIOS. Fast Boot can also skip USB init. |
| Chassis Fan 1–5 Q-Fan source | Monitor → Q-Fan Configuration (p98) | CPU | `T_Sensor` only works with a thermistor on the `T_SENSOR` header. Without one, the BIOS warns and the fans do not follow anything useful. |

## Check, not changed on 2026-12-18

These were not in the F10 change list on 2026-12-18. The OS-side checks
passed, so the defaults are fine:

| Setting | Where (E25269) | OS-side check |
|---|---|---|
| SVM Mode | Advanced → CPU Configuration (p50) | `kvm_amd` loaded, `svm` in `/proc/cpuinfo` |
| Above 4G Decoding, Re-Size BAR | Advanced → PCI Subsystem Settings (p50) | `lspci -vvs 03:00.0`: BAR 0 32 GB |
| Native ASPM | Advanced → Onboard Devices Configuration (p54) | `/sys/module/pcie_aspm/parameters/policy` |
| Intel LAN, 10G LAN | Advanced → Onboard Devices Configuration (p54) | both NICs in `ip -br link` |
| ECC | Advanced → AMD CBS (p57) | Auto (= on where the DIMMs support it) |

There is no SP5100 TCO switch in the BIOS. The watchdog comes from the
`sp5100_tco` kernel module (`lsmod`). "Core Watchdog" in CBS is something else.

## Open

- **Memory speed:** after the reset, `dmidecode -t memory` shows 3600 MT/s
  configured, on DIMMs rated 5600. The speed before the reset was not
  recorded. EXPO is under Ai Tweaker → Ai Overclock Tuner (p17). With four
  64 GB DIMMs, a lower speed may be the stable one, so measure before and
  after.

## After any change

From a machine on the LAN:

```
ssh root@ernst.skynet.lan 'ip -br link | grep -E "trunk0|fritzlan0"; ls -l /dev/jellyfin-igpu-render; lspci -vvs 09:00.0 | grep LnkSta:'
```

Expected: both NICs `UP`, the symlink points at a `renderD*`, and the HBA
reports `Speed 8GT/s, Width x4`.
