# ernst: slot-12 drive drop, 2026-08-11

## What happened

The zroot mirror leg in SAS enclosure slot 12 (PM1653, `wwn-0x50025380a5914360`,
`disk.system-a`) dropped off the bus at 13:24:09 after 11 days in service:
write errors (`error=5 type=2`), then
`mpt3sas_transport_port_remove … slot(12)`. zroot ran DEGRADED on the other
leg; zdata was unaffected.

The previous drive in that slot (a PM1643a) had failed the same way and was
replaced in #23 on 2026-08-03. Two SAS SSDs dying in one slot within weeks
pointed at the slot side (cable, backplane connector, HBA channel) rather than
the drives. In the days before, the PCIe port `0000:09:05.0` logged
correctable AER errors and, on 08-10, a fatal one that also detached the I226-V
NIC.

## Impact

- **`/boot` was gone with it:** the only ESP lived on that disk, so
  bootloader installs (and with them deploys) failed at systemd-boot's
  `check-mountpoints`, which is how the drop was noticed, three days late.
- One more leg loss would have lost zroot.

## Outcome

MEASURED 2026-12-07: the same drive is ONLINE in the mirror again and zroot is
healthy. The slot-side suspicion stands. Reasoned, not measured: the
[HBA overheating found on 2026-12-04](ernst-freeze-hba-overheat-2026-12-04.md)
(mpt3sas at 110 °C, repeated diagnostic resets) fits a slot that "eats" drives
better than two bad drives do.

## Lessons and follow-ups

- **A single ESP is a single point of failure.** `mirroredBoots` (a second ESP
  on `disk.system-b`) was prepared in #32 but needs a reinstall to partition:
  still open, there is one ESP today.
- **Pool degradation must alert**, not surface through a failed deploy: ZED →
  ntfy (`clanarchy.zfs.ntfy`) now does this.
- Do not cold-reboot a machine whose only ESP is gone without console access.
- Drive replacement procedure: [ernst zroot drive replacement](../runbooks/ernst-zroot-drive-replacement.md)
  (Case A). The raw capture from 2026-08-14 is in
  `ernst-slot12-drop-2026-08-11/capture-20260814-110526.log` next to this file.
