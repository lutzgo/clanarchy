# Grafana dashboards, as Nix. Imported by monitoring.nix's server role, which
# writes each attribute to <folder>/<name>.json and provisions the tree with
# folders from the directory structure.
#
# Written against the metric names this Prometheus actually holds — measured
# on ernst 2026-12-04 — rather than vendored from grafana.com, where a
# dashboard is written for whatever exporter version its author had. One
# panel is one line here; the helpers do the JSON and the layout.
#
# The fleet overview (monitoring-dashboard.json) stays a JSON file: it
# predates this and is the one every alert links to.
{lib}: let
  ds = {
    type = "prometheus";
    uid = "clanarchy-prometheus";
  };

  # ── Panels ────────────────────────────────────────────────────────────────
  # `t`: a target, PromQL plus legend.  `w`/`h`: width (of 24) and height.
  t = expr: legend: {
    inherit expr;
    legendFormat = legend;
    datasource = ds;
  };

  base = type: title: targets: extra:
    {
      inherit type title targets;
      datasource = ds;
      w = extra.w or 12;
      h = extra.h or 8;
    }
    // removeAttrs extra ["w" "h" "unit" "min" "max" "thresholds" "decimals" "stack" "options" "overrides"];

  # Only what is set: Grafana reads an absent `min` as "auto", a JSON null not
  # necessarily so.
  defaults = extra:
    lib.filterAttrs (_: v: v != null) {
      unit = extra.unit or "short";
      decimals = extra.decimals or null;
      min = extra.min or null;
      max = extra.max or null;
    }
    // {
      thresholds = {
        mode = "absolute";
        steps =
          extra.thresholds or [
            {
              color = "green";
              value = null;
            }
          ];
      };
    };

  timeseries = title: targets: extra:
    base "timeseries" title targets extra
    // {
      fieldConfig = {
        defaults =
          defaults extra
          // {
            custom = {
              fillOpacity = 10;
              lineWidth = 1;
              showPoints = "never";
              spanNulls = true;
              stacking.mode =
                if extra.stack or false
                then "normal"
                else "none";
            };
          };
        overrides = extra.overrides or [];
      };
      options = {
        legend = {
          displayMode = "list";
          placement = "bottom";
          showLegend = true;
        };
        tooltip.mode = "multi";
      };
    };

  stat = title: targets: extra:
    base "stat" title targets ({
        w = 4;
        h = 4;
      }
      // extra)
    // {
      fieldConfig = {
        defaults = defaults extra;
        overrides = [];
      };
      options = {
        colorMode = "value";
        graphMode = "area";
        reduceOptions = {
          calcs = ["lastNotNull"];
          fields = "";
          values = false;
        };
      };
    };

  bargauge = title: targets: extra:
    base "bargauge" title targets extra
    // {
      fieldConfig = {
        defaults = defaults extra;
        overrides = [];
      };
      options = {
        displayMode = "gradient";
        orientation = "horizontal";
        reduceOptions = {
          calcs = ["lastNotNull"];
          fields = "";
          values = false;
        };
      };
    };

  # An instant table of label values (e.g. what is playing now). `columns`:
  # the labels to show, in order; everything else is hidden.
  table = title: expr: columns: extra:
    base "table" title [
      ((t expr "")
        // {
          instant = true;
          format = "table";
        })
    ]
    extra
    // {
      fieldConfig = {
        defaults = {};
        overrides = [];
      };
      options.showHeader = true;
      transformations = [
        {
          id = "organize";
          options = {
            excludeByName = {
              Time = true;
              Value = true;
              __name__ = true;
              job = true;
              instance = true;
            };
            indexByName = lib.listToAttrs (lib.imap0 (i: c: lib.nameValuePair c i) columns);
          };
        }
      ];
    };

  row = title: {
    type = "row";
    inherit title;
    collapsed = false;
    panels = [];
    w = 24;
    h = 1;
  };

  # Left to right, wrapping at 24 columns; a row starts a new line.
  layout = panels: let
    step = acc: p: let
      w = p.w;
      h = p.h;
      fits = acc.x + w <= 24 && p.type != "row";
      x =
        if fits
        then acc.x
        else 0;
      y =
        if fits
        then acc.y
        else acc.y + acc.rowH;
    in {
      x = x + w;
      inherit y;
      rowH =
        if fits
        then lib.max acc.rowH h
        else h;
      out =
        acc.out
        ++ [
          (removeAttrs p ["w" "h"]
            // {
              id = builtins.length acc.out + 1;
              gridPos = {inherit x y w h;};
            })
        ];
    };
  in
    (lib.foldl' step {
        x = 0;
        y = 0;
        rowH = 0;
        out = [];
      }
      panels)
    .out;

  # A dashboard. `vars`: template variables.
  dashboard = {
    uid,
    title,
    tags ? [],
    vars ? [],
    time ? "now-24h",
    panels,
  }: {
    inherit uid title;
    tags = ["clanarchy"] ++ tags;
    editable = false;
    schemaVersion = 39;
    timezone = "browser";
    refresh = "1m";
    time = {
      from = time;
      to = "now";
    };
    templating.list = vars;
    panels = layout panels;
  };

  queryVar = name: label: query: {
    inherit name label query;
    type = "query";
    datasource = ds;
    definition = query;
    refresh = 2;
    includeAll = true;
    multi = true;
    current = {
      text = ["All"];
      value = ["$__all"];
    };
    sort = 1;
  };

  pct = {
    unit = "percent";
    min = 0;
    max = 100;
  };
  hot = [
    {
      color = "green";
      value = null;
    }
    {
      color = "orange";
      value = 70;
    }
    {
      color = "red";
      value = 85;
    }
  ];
  zeroIsGood = [
    {
      color = "green";
      value = null;
    }
    {
      color = "red";
      value = 1;
    }
  ];
in {
  # ── Fleet ───────────────────────────────────────────────────────────────────
  "Fleet/machines" = dashboard {
    uid = "clanarchy-machines";
    title = "Machines";
    tags = ["fleet"];
    vars = [(queryVar "instance" "Machine" "label_values(node_uname_info, instance)")];
    panels = [
      (stat "Up" [(t ''up{job="node", instance=~"$instance"}'' "{{instance}}")] {
        w = 6;
        thresholds = [
          {
            color = "red";
            value = null;
          }
          {
            color = "green";
            value = 1;
          }
        ];
      })
      (stat "Uptime" [(t ''time() - node_boot_time_seconds{instance=~"$instance"}'' "{{instance}}")] {
        w = 6;
        unit = "s";
      })
      (stat "Failed units" [(t ''sum by (instance) (node_systemd_unit_state{state="failed", instance=~"$instance"})'' "{{instance}}")] {
        w = 6;
        thresholds = zeroIsGood;
      })
      (stat "Battery" [(t ''node_power_supply_capacity{instance=~"$instance", power_supply=~"BAT.*"}'' "{{instance}}")] (pct // {w = 6;}))
      (row "Load")
      (timeseries "CPU busy" [(t ''100 - avg by (instance) (rate(node_cpu_seconds_total{mode="idle", instance=~"$instance"}[$__rate_interval])) * 100'' "{{instance}}")] pct)
      (timeseries "Load (1 min) per core" [(t ''node_load1{instance=~"$instance"} / on (instance) count by (instance) (node_cpu_seconds_total{mode="idle", instance=~"$instance"})'' "{{instance}}")] {})
      (timeseries "Memory used" [(t ''(1 - node_memory_MemAvailable_bytes{instance=~"$instance"} / node_memory_MemTotal_bytes{instance=~"$instance"}) * 100'' "{{instance}}")] pct)
      (timeseries "Swap used" [(t ''node_memory_SwapTotal_bytes{instance=~"$instance"} - node_memory_SwapFree_bytes{instance=~"$instance"}'' "{{instance}}")] {unit = "bytes";})
      (row "Disks and network")
      (bargauge "Filesystem used" [(t ''100 - node_filesystem_avail_bytes{fstype!~"tmpfs|ramfs|overlay|squashfs|vfat", instance=~"$instance"} / node_filesystem_size_bytes{fstype!~"tmpfs|ramfs|overlay|squashfs|vfat", instance=~"$instance"} * 100'' "{{instance}} {{mountpoint}}")] (pct // {thresholds = hot;}))
      (timeseries "Disk I/O" [
        (t ''sum by (instance) (rate(node_disk_read_bytes_total{instance=~"$instance"}[$__rate_interval]))'' "{{instance}} read")
        (t ''-sum by (instance) (rate(node_disk_written_bytes_total{instance=~"$instance"}[$__rate_interval]))'' "{{instance}} write")
      ] {unit = "Bps";})
      (timeseries "Network" [
        (t ''sum by (instance) (rate(node_network_receive_bytes_total{device!~"lo|v[eb]-.*|tap-.*|zt.*|docker.*|podman.*", instance=~"$instance"}[$__rate_interval]))'' "{{instance}} in")
        (t ''-sum by (instance) (rate(node_network_transmit_bytes_total{device!~"lo|v[eb]-.*|tap-.*|zt.*|docker.*|podman.*", instance=~"$instance"}[$__rate_interval]))'' "{{instance}} out")
      ] {unit = "Bps";})
      (timeseries "Hottest sensor" [(t ''max by (instance) (node_hwmon_temp_celsius{instance=~"$instance"})'' "{{instance}}")] {
        unit = "celsius";
        thresholds = hot;
      })
    ];
  };

  "Fleet/storage" = dashboard {
    uid = "clanarchy-storage";
    title = "Storage (ernst)";
    tags = ["fleet" "zfs"];
    time = "now-7d";
    panels = [
      (stat "Pool health" [(t ''zfs_pool_health'' "{{pool}}")] {
        w = 6;
        # zfs_exporter: 0 online, anything else degraded/faulted/…
        thresholds = zeroIsGood;
      })
      (stat "HBA temperature" [(t ''clanarchy_hba_temperature_celsius'' "controller {{controller}}")] {
        w = 6;
        unit = "celsius";
        thresholds = [
          {
            color = "green";
            value = null;
          }
          {
            color = "orange";
            value = 75;
          }
          {
            color = "red";
            value = 90;
          }
        ];
      })
      (stat "HBA resets, 24 h" [(t ''increase(clanarchy_hba_ioc_resets_total[24h])'' "{{board}}")] {
        w = 6;
        thresholds = zeroIsGood;
      })
      (stat "ARC size" [(t ''node_zfs_arc_size{instance="ernst"}'' "ARC")] {
        w = 6;
        unit = "bytes";
      })
      (row "Pools")
      (bargauge "Pool used" [(t ''zfs_pool_allocated_bytes / zfs_pool_size_bytes * 100'' "{{pool}}")] (pct // {thresholds = hot;}))
      (timeseries "Pool free" [(t ''zfs_pool_free_bytes'' "{{pool}}")] {unit = "bytes";})
      (timeseries "Fragmentation" [(t ''zfs_pool_fragmentation_ratio * 100'' "{{pool}}")] pct)
      (timeseries "ARC hit ratio" [(t ''rate(node_zfs_arc_hits{instance="ernst"}[$__rate_interval]) / (rate(node_zfs_arc_hits{instance="ernst"}[$__rate_interval]) + rate(node_zfs_arc_misses{instance="ernst"}[$__rate_interval])) * 100'' "hit %")] pct)
      (row "Disks and controller")
      (timeseries "Disk temperature" [(t ''smartctl_device_temperature{temperature_type="current"}'' "{{device}}")] {
        unit = "celsius";
        thresholds = hot;
      })
      (timeseries "HBA temperature" [(t ''clanarchy_hba_temperature_celsius'' "controller {{controller}}")] {unit = "celsius";})
      (bargauge "SMART self-assessment (1 = passed)" [(t ''smartctl_device_smart_status'' "{{device}}")] {
        thresholds = [
          {
            color = "red";
            value = null;
          }
          {
            color = "green";
            value = 1;
          }
        ];
      })
      (timeseries "Written per day" [(t ''increase(smartctl_device_bytes_written[1d])'' "{{device}}")] {unit = "bytes";})
    ];
  };

  # ── Services ────────────────────────────────────────────────────────────────
  "Services/ingress-security" = dashboard {
    uid = "clanarchy-ingress";
    title = "Ingress and security";
    tags = ["traefik" "authelia" "crowdsec"];
    panels = [
      (stat "TLS certificate, days left" [(t ''min((traefik_tls_certs_not_after - time()) / 86400)'' "days")] {
        w = 6;
        decimals = 0;
        thresholds = [
          {
            color = "red";
            value = null;
          }
          {
            color = "orange";
            value = 14;
          }
          {
            color = "green";
            value = 30;
          }
        ];
      })
      (stat "Open connections" [(t ''sum(traefik_open_connections{entrypoint!="metrics"})'' "open")] {w = 6;})
      (stat "Logins failed, 24 h" [(t ''sum(increase(authelia_authn{success="false"}[24h])) or vector(0)'' "failed")] {
        w = 6;
        thresholds = zeroIsGood;
      })
      (stat "CrowdSec alerts, 24 h" [(t ''sum(increase(cs_alerts[24h]))'' "alerts")] {w = 6;})
      (row "Traefik")
      (timeseries "Requests by status" [(t ''sum by (code) (rate(traefik_entrypoint_requests_total{entrypoint!="metrics"}[$__rate_interval]))'' "{{code}}")] {
        unit = "reqps";
        stack = true;
      })
      (timeseries "Latency p50 / p95" [
        (t ''histogram_quantile(0.5, sum by (le) (rate(traefik_entrypoint_request_duration_seconds_bucket{entrypoint!="metrics"}[$__rate_interval])))'' "p50")
        (t ''histogram_quantile(0.95, sum by (le) (rate(traefik_entrypoint_request_duration_seconds_bucket{entrypoint!="metrics"}[$__rate_interval])))'' "p95")
      ] {unit = "s";})
      (timeseries "5xx share" [(t ''sum(rate(traefik_entrypoint_requests_total{code=~"5..", entrypoint!="metrics"}[$__rate_interval])) / sum(rate(traefik_entrypoint_requests_total{entrypoint!="metrics"}[$__rate_interval])) * 100'' "5xx %")] pct)
      (timeseries "Traffic" [
        (t ''sum(rate(traefik_entrypoint_requests_bytes_total[$__rate_interval]))'' "in")
        (t ''-sum(rate(traefik_entrypoint_responses_bytes_total[$__rate_interval]))'' "out")
      ] {unit = "Bps";})
      (row "Authelia")
      (timeseries "Logins" [(t ''sum by (success) (rate(authelia_authn[$__rate_interval])) * 3600'' "success={{success}}")] {unit = "short";})
      (timeseries "Second factor" [(t ''sum by (type, success) (rate(authelia_authn_second_factor[$__rate_interval])) * 3600'' "{{type}} success={{success}}")] {})
      (row "CrowdSec")
      (bargauge "Alerts by scenario, 7 d" [(t ''sum by (reason) (increase(cs_alerts[7d]))'' "{{reason}}")] {})
      (timeseries "Log lines parsed" [(t ''sum by (source) (rate(cs_parser_hits_total[$__rate_interval]))'' "{{source}}")] {unit = "short";})
    ];
  };

  "Services/media-automation" = dashboard {
    uid = "clanarchy-arr";
    title = "Media automation";
    tags = ["arr" "qbittorrent"];
    panels = [
      (stat "Series" [(t ''sonarr_series_total'' "series")] {})
      (stat "Episodes missing" [(t ''sonarr_missing_episodes_total'' "episodes")] {})
      (stat "Movies" [(t ''radarr_movies_total'' "movies")] {})
      (stat "Movies missing" [(t ''radarr_missing_movies_total'' "movies")] {})
      (stat "Requests (Seerr)" [(t ''seerr_request_total'' "requests")] {})
      (stat "Subtitles wanted" [(t ''bazarr_wanted_episodes_total + bazarr_wanted_movies_total'' "wanted")] {})
      (row "Queues")
      (timeseries "Download queues" [
        (t ''sonarr_queue_count'' "Sonarr")
        (t ''radarr_queue_count'' "Radarr")
      ] {})
      (timeseries "Queue errors and warnings" [
        (t ''sonarr_queue_error'' "Sonarr error")
        (t ''sonarr_queue_warning'' "Sonarr warning")
        (t ''radarr_queue_error'' "Radarr error")
        (t ''radarr_queue_warning'' "Radarr warning")
      ] {})
      (timeseries "Missing over time" [
        (t ''sonarr_missing_episodes_total'' "episodes")
        (t ''radarr_missing_movies_total'' "movies")
      ] {})
      (timeseries "Library on disk" [
        (t ''sum(sonarr_disk_size_total)'' "series")
        (t ''sum(radarr_disk_size_total)'' "movies")
        (t ''max(radarr_free_disk_size)'' "free")
      ] {unit = "bytes";})
      (row "Indexers (Prowlarr)")
      (timeseries "Grabs and failed queries" [
        # Already per hour: Scraparr asks Prowlarr for the last hour only
        # (see pkgs/scraparr.nix), so these gauges are not running totals.
        (t ''prowlarr_grabs_by_indexer_total'' "grabs / h")
        (t ''prowlarr_failed_queries_by_indexer_total'' "failed queries / h")
      ] {})
      (timeseries "Queries" [(t ''prowlarr_queries_by_indexer_total'' "queries / h")] {})
      (row "qBittorrent")
      (timeseries "Transfer" [
        (t ''qbittorrent_global_download_speed_bytes'' "down")
        (t ''-qbittorrent_global_upload_speed_bytes'' "up")
      ] {unit = "Bps";})
      (bargauge "Torrents by state" [(t ''qbittorrent_torrent_states > 0'' "{{name}}")] {})
      (stat "Ratio" [(t ''qbittorrent_global_ratio'' "ratio")] {
        w = 6;
        decimals = 2;
      })
      (stat "Peers" [(t ''qbittorrent_global_total_peer_connections'' "peers")] {w = 6;})
      (stat "Free on disk" [(t ''qbittorrent_global_free_space_on_disk_bytes'' "free")] {
        w = 6;
        unit = "bytes";
      })
      (stat "DHT nodes" [(t ''qbittorrent_global_dht_nodes'' "nodes")] {w = 6;})
    ];
  };

  "Services/mail" = dashboard {
    uid = "clanarchy-mail";
    title = "Mail (goclan.org)";
    tags = ["mail" "postfix"];
    time = "now-7d";
    panels = [
      (stat "Queue" [(t ''sum(postfix_showq_queue_depth)'' "messages")] {w = 6;})
      (stat "Deferred" [(t ''sum(postfix_smtp_status_deferred)'' "deferred")] {
        w = 6;
        thresholds = zeroIsGood;
      })
      (stat "On a blocklist" [(t ''sum(clanarchy_mail_dnsbl_listed)'' "lists")] {
        w = 6;
        thresholds = zeroIsGood;
      })
      (stat "FCrDNS" [(t ''min(clanarchy_mail_fcrdns_ok)'' "ok")] {
        w = 6;
        thresholds = [
          {
            color = "red";
            value = null;
          }
          {
            color = "green";
            value = 1;
          }
        ];
      })
      (timeseries "Received, sent, delivered (per hour)" [
        (t ''sum(increase(postfix_smtpd_messages_processed_total[1h]))'' "received")
        (t ''sum(increase(postfix_smtp_messages_processed_total[1h]))'' "sent")
        (t ''sum(increase(postfix_virtual_delivered_total[1h]))'' "delivered")
      ] {})
      (timeseries "Rejected, bounced, deferred (per hour)" [
        (t ''sum(increase(postfix_smtpd_messages_rejected_total[1h])) or vector(0)'' "rejected")
        (t ''sum(increase(postfix_smtp_bounced_messages_by_dsn_total[1h])) or vector(0)'' "bounced")
        (t ''sum(increase(postfix_smtp_deferred_messages_total[1h]))'' "deferred")
      ] {})
      (timeseries "SMTP connections (per hour)" [(t ''sum(increase(postfix_smtpd_connects_total[1h]))'' "connects")] {})
      (timeseries "SASL failures (per hour)" [(t ''sum(increase(postfix_smtpd_sasl_authentication_failures_total[1h]))'' "failures")] {})
    ];
  };

  "Services/jellyfin" = dashboard {
    uid = "clanarchy-jellyfin";
    title = "Jellyfin";
    tags = ["jellyfin" "media"];
    panels = [
      (stat "API" [(t ''jellyfin_up'' "up")] {
        thresholds = [
          {
            color = "red";
            value = null;
          }
          {
            color = "green";
            value = 1;
          }
        ];
      })
      (stat "Playing now" [(t ''count(jellyfin_now_playing{paused="false"}) or vector(0)'' "playing")] {})
      (stat "Transcoding now" [(t ''count(jellyfin_now_playing{play_method="Transcode"}) or vector(0)'' "transcodes")] {})
      (stat "Movies" [(t ''jellyfin_library_items{type="movie"}'' "movies")] {})
      (stat "Series" [(t ''jellyfin_library_items{type="series"}'' "series")] {})
      (stat "Episodes" [(t ''jellyfin_library_items{type="episode"}'' "episodes")] {})
      (table "Now playing" ''jellyfin_now_playing'' ["user" "title" "type" "client" "device" "play_method" "hw" "paused"] {
        w = 24;
        h = 7;
      })
      (timeseries "Streams by user" [(t ''count by (user) (jellyfin_now_playing{paused="false"})'' "{{user}}")] {stack = true;})
      (timeseries "Streams by play method" [(t ''count by (play_method) (jellyfin_now_playing)'' "{{play_method}}")] {stack = true;})
      # One sample per scrape (60 s), so samples / 60 is hours.
      (bargauge "Hours watched, 7 days" [(t ''sum by (user) (count_over_time(jellyfin_now_playing{paused="false"}[7d])) / 60'' "{{user}}")] {
        unit = "h";
        decimals = 1;
      })
      (timeseries "Transcode bitrate" [(t ''sum(jellyfin_stream_bitrate_bytes_per_second) * 8 or vector(0)'' "bitrate")] {unit = "bps";})
    ];
  };

  "Services/apps" = dashboard {
    uid = "clanarchy-apps";
    title = "Apps";
    tags = ["navidrome" "miniflux" "jellyfin" "llama"];
    panels = [
      (stat "Feeds" [(t ''miniflux_feeds{status="total"}'' "feeds")] {})
      (stat "Broken feeds" [(t ''miniflux_broken_feeds'' "broken")] {thresholds = zeroIsGood;})
      (stat "Unread" [(t ''miniflux_entries{status="unread"}'' "unread")] {})
      (stat "Tracks" [(t ''db_model_totals{model="media"}'' "tracks")] {})
      (stat "Albums" [(t ''db_model_totals{model="album"}'' "albums")] {})
      (stat "Artists" [(t ''db_model_totals{model="artist"}'' "artists")] {})
      (row "Jellyfin (server)")
      (timeseries "Requests" [(t ''sum by (code) (rate(http_requests_received_total{job="jellyfin"}[$__rate_interval]))'' "{{code}}")] {
        unit = "reqps";
        stack = true;
      })
      (timeseries "Requests in progress" [(t ''sum(http_requests_in_progress{job="jellyfin"})'' "in progress")] {})
      (row "Navidrome")
      (timeseries "Requests" [(t ''sum(rate(http_request_count{job="navidrome"}[$__rate_interval]))'' "requests")] {unit = "reqps";})
      (timeseries "Library scans (per day)" [(t ''sum(increase(media_scans[1d]))'' "scans")] {})
      (row "Local AI (llama-swap host view)")
      (timeseries "Memory" [
        (t ''llamaswap_memory_used_bytes'' "used")
        (t ''llamaswap_memory_total_bytes'' "total")
      ] {unit = "bytes";})
      (timeseries "CPU" [(t ''llamaswap_cpu_util_percent'' "cpu %")] pct)
    ];
  };

  # ── Home ────────────────────────────────────────────────────────────────────
  "Home/home-assistant" = dashboard {
    uid = "clanarchy-home";
    title = "Home Assistant";
    tags = ["homeassistant"];
    panels = [
      (stat "Entities unavailable" [(t ''count(homeassistant_entity_available == 0)'' "unavailable")] {
        w = 6;
        thresholds = zeroIsGood;
      })
      (stat "Batteries below 20 %" [(t ''count(homeassistant_sensor_battery_percent < 20) or vector(0)'' "low")] {
        w = 6;
        thresholds = zeroIsGood;
      })
      (stat "Power now" [(t ''sum(homeassistant_sensor_power_w)'' "W")] {
        w = 6;
        unit = "watt";
      })
      (stat "Energy today" [(t ''sum(increase(homeassistant_sensor_energy_kwh[1d]))'' "kWh")] {
        w = 6;
        unit = "kwatth";
        decimals = 2;
      })
      (timeseries "Temperatures" [(t ''homeassistant_sensor_temperature_celsius'' "{{friendly_name}}")] {
        unit = "celsius";
        h = 10;
      })
      (timeseries "Power" [(t ''homeassistant_sensor_power_w'' "{{friendly_name}}")] {
        unit = "watt";
        h = 10;
      })
      (timeseries "Soil moisture" [(t ''homeassistant_sensor_moisture_percent'' "{{friendly_name}}")] pct)
      (bargauge "Batteries" [(t ''sort(homeassistant_sensor_battery_percent)'' "{{friendly_name}}")] (pct
        // {
          h = 12;
          thresholds = [
            {
              color = "red";
              value = null;
            }
            {
              color = "orange";
              value = 20;
            }
            {
              color = "green";
              value = 40;
            }
          ];
        }))
    ];
  };
}
