# UniFi dashboards (vendored)

Grafana dashboards from the unpoller project, for the `unifi` job
(`services.prometheus.exporters.unpoller` in the monitoring container). Vendored
rather than written in `../monitoring-dashboards.nix` because they are
maintained against unpoller's metric names; the UniFi metrics could not be
measured before the controller account existed.

| File | grafana.com id | Revision | Upstream title |
|---|---|---|---|
| `sites.json` | 11311 | 5 | UniFi-Poller: Network Sites - Prometheus |
| `switches.json` | 11312 | 9 | UniFi-Poller: USW Insights - Prometheus |
| `gateway.json` | 11313 | 9 | UniFi-Poller: USG Insights - Prometheus (the UDM Pro is a gateway to unpoller) |
| `access-points.json` | 11314 | 10 | UniFi-Poller: UAP Insights - Prometheus |
| `clients.json` | 11315 | 9 | UniFi-Poller: Client Insights - Prometheus |

Fetched 2026-12-04 (`https://grafana.com/api/dashboards/<id>/revisions/latest/download`),
MIT-licensed like unpoller. Changed only where it has to be: the `${DS_PROMETHEUS}`
/ `${DS_UNIFI_POLLER}` inputs point at the provisioned datasource
(`clanarchy-prometheus`), `__inputs`/`__requires`/`id` are dropped, and uid,
title, tags and `editable = false` are ours.

Checked against unpoller 5.6.3's source: 106 of the 108 metric names these
query exist; `unpoller_device_port_satisfaction_percent` and
`unpoller_site_aps` do not, so a panel built on them stays empty.
