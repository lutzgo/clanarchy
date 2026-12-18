# ernst — overnight freeze, SAS HBA overheating, 2026-12-04

## Summary

- **Machine:** ernst.
- **What happened:** ernst froze at 01:37 and came back up at 02:29, then
  waited at the zroot passphrase prompt until 07:01. Until then ernst and
  everything on it was unreachable.
- **Not a power cut:** lgo confirmed there was none, only an internet outage
  in the night. Whether that outage and the freeze are related is unknown.
- **Found after the reset:** the SAS HBA in front of zdata (Broadcom
  SAS9305-16i, `mpt3sas_cm0`, fw 09.00.100.00) ran at **106–112 °C** and did
  **98 IOC (firmware fault) resets** while ernst sat at the prompt. In the
  previous boot (2026-11-25 → 12-04) not one HBA temperature warning was
  logged.
- **Data:** both pools `ONLINE`, no known data errors, last zdata scrub
  2026-12-01 clean.
- **Cause of the freeze:** not proven. Most likely the HBA overheating; see
  below.

## Timeline (CET)

| Time | Event |
|---|---|
| 12-04 01:37:01 | The previous boot's journal ends mid-stream, during routine timer and podman healthcheck output. No shutdown, no panic, pstore empty. |
| 12-04 02:29:10 | New boot. The reset source is unknown: `RuntimeWatchdogSec` was 0, so the TCO watchdog was not armed. |
| 12-04 02:46 | First `mpt3sas_cm0: Temperature Threshold … exceeded`, 106 °C, 17 min into an idle initrd. |
| 12-04 03:01 → 07:00 | `mpt3sas_cm0: sending diag reset !!` about every 3 min, 98 in total (`ioc_reset_count`). |
| 12-04 07:01 | zroot unlocked through initrd ssh. The resets stop after switch-root, but the threshold warning keeps going at 110–112 °C. |
| 12-04 07:10 | `storcli64 /c0 show temperature` reads ROC 96–99 °C, then 92 °C a few minutes later. |

## What the other sensors said

Prometheus (step 15 min, 22:00 → 01:40) shows Tctl 79–95 °C, NVMe/disks
max 59–60 °C, NIC 69 °C and load5 ~2, all flat. Nothing in them predicted
the freeze. Prometheus had no HBA temperature at all: the card has no hwmon
device, and the kernel only logs its temperature after the card's own
threshold has been crossed.

## Reasoning (not measured)

An HBA that overheats while idling in the initrd, after nine days without a
single threshold warning, points to changed airflow over the card (a
stopped fan, a displaced cable or shroud, dust) rather than load. An HBA
faulting under a mounted pool can stall I/O badly enough to wedge the host.
Whether that is what froze it at 01:37 cannot be shown from the logs.

The 2026-08-11 slot-12 drop ([incident](ernst-slot12-drop-2026-08-11.md))
was on this same HBA. Heat is worth keeping in mind as a common factor.

## Changes

- `exporters.hba` in the monitoring service: `storcli` ROC temperature and
  sysfs `ioc_reset_count`, every minute. Alerts `HbaTemperatureHigh`
  (> 95 °C for 5 min), `HbaResetting` (any reset in 30 min) and
  `HbaCollectorFailing`.
- `RuntimeWatchdogSec = 2min` on ernst, with `sp5100_tco` loaded in stage 1,
  so a future freeze resets the board within minutes. It still stops at the
  passphrase prompt afterwards ([remote unlock](../guides/remote-unlock.md)).

## Still open

- Physically check the airflow over the HBA.
  - **2026-12-18:** the card moved to the chipset slot `PCIEX16(G4)`, away from
    the GPU's exhaust ([incident](ernst-hba-slot-move-2026-12-18.md)). ROC
    73 °C idle, 0 IOC resets afterwards. A zdata scrub under load is the test:
    above 85 °C, a fan aimed at the heatsink is the next step.
