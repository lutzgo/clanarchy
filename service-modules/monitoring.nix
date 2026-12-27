# @clanarchy/monitoring: node_exporter on every machine (roles.client); Prometheus,
# Alertmanager, alertmanager-ntfy and Grafana in one nspawn container on ernst (roles.server).
# Scrape targets are derived from role membership, which is why this is a clan service.
#
# The container has two legs. eth0 (VLAN 90) is how Traefik reaches Grafana. mon0 is a
# point-to-point ULA veth to the host: it reaches ernst's own exporters, and the host
# forwards and SNATs it onto ZeroTier (zt+) to reach the laptops, so scrapes arrive from
# ernst's ZeroTier address.
#
# Exporters listen on [::] and are restricted by ip6tables to the server's ZeroTier address
# and the container's mon0 address (not `openFirewall`: it renders through iptables too,
# where an IPv6 source fails).
#
# Alerting: ZED owns pool and vdev state (it works when this container is down), so there
# is no zfs_pool_health rule; Prometheus owns everything else, including ZedNotRunning.
# Both publish to the same ntfy topic. Prometheus has no route; debug with
#   nixos-container run monitoring -- curl -s localhost:9090/api/v1/...
{
  config,
  lib,
  clanLib,
  directory,
  ...
}: let
  # Upstream default ports, in one place for the firewall, the scrape config and Traefik.
  ports = {
    node = 9100; # prometheus-node-exporter
    zfs = 9134; # prometheus-zfs-exporter
    smartctl = 9633; # prometheus-smartctl-exporter
    traefik = 8082; # Traefik's metrics entryPoint (M5, added by M6)
    prometheus = 9090;
    alertmanager = 9093;
    ntfyBridge = 8000; # alertmanager-ntfy, loopback only
    grafana = 3000;
    llama = 11434; # llama-swap (M19), via the mon0 proxy
    jellyfinApi = 9711; # monitoring-jellyfin-exporter.py, loopback inside the container
    unpoller = 9130; # UniFi (unpoller), loopback inside the container
  };

  # The host-container point-to-point link: an unrouted ULA, /128 on both ends.
  # The veth is named mon0 on both sides.
  monVeth = "mon0";
  monHostAddr = "fdca:fe90::1"; # ernst
  monContainerAddr = "fdca:fe90::2"; # the monitoring container

  # A peer's ZeroTier address from clan vars (shared, non-secret). null instead of a throw:
  # a client added before `clan vars generate` must not fail every machine's evaluation.
  ztIpOf = instance: machineName:
    clanLib.getPublicValue {
      generator = "zerotier-ip-${machineName}-${instance}";
      file = "ip";
      flake = directory;
      default = null;
    };
in {
  _class = "clan.service";
  manifest.name = "@clanarchy/monitoring";
  manifest.description = "Prometheus, Alertmanager and Grafana on one machine; node_exporter on all of them.";
  manifest.readme = builtins.readFile ./monitoring.md;

  # roles.client: every machine.
  roles.client = {
    description = "Exports host metrics for the monitoring server to scrape.";

    interface.options = {
      alwaysOn = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether this machine is expected to be reachable at all times.

          ONLY alwaysOn machines get the `InstanceDown` alert.  This is not a
          nicety: miralda, biene and birte are a laptop, a laptop and a
          handheld.  They are asleep, shut, or out of the house for most of any
          given week, so `up == 0` is their NORMAL state and an alert on it
          would fire several times a day, teach everyone to ignore the topic,
          and take the real alerts down with it.

          Their metrics are still collected and still graphed, and every rule
          whose data they produce still applies whenever they ARE up — which,
          with the optional exporters off, means `FilesystemFillingUp`.  What
          this setting drops is exactly one rule, and only for them.
        '';
      };

      exporters = {
        zfs = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Run prometheus-zfs-exporter (pool health, capacity, fragmentation).

            Off by default even though miralda and biene are ZFS machines: on a
            laptop the pool is one mirror-less vdev on the disk the machine
            cannot boot without, so "the pool is degraded" and "the laptop is
            dead" are the same event and ZED already reports it.  The exporter
            earns its place on a machine with redundancy to lose.

            This is NOT node_exporter's built-in `zfs` collector, which reports
            ARC statistics from /proc/spl/kstat/zfs and knows nothing about
            pool state.  Different data, different exporter, both useful.
          '';
        };

        smartctl = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Run prometheus-smartctl-exporter (per-device SMART, including the
            self-assessment that backs the `SmartFailurePredicted` alert).

            It needs CAP_SYS_RAWIO and CAP_SYS_ADMIN and it re-queries every
            device on a timer, which is a real cost on a battery.  Machines
            with disks worth pre-emptively replacing want it; laptops do not.

            node_exporter has no equivalent collector — its `smartmon` support
            is a textfile-collector shell script, not a built-in — so this is
            the only way to get the data without a cron job writing .prom files.
          '';
        };

        arc = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Enable node_exporter's `zfs` collector, which reports ARC
            statistics (hit ratio, size, evictions) from
            /proc/spl/kstat/zfs.

            NOT the same thing as `exporters.zfs` above, despite the names —
            and that is the trap this option exists to make visible.  The
            dedicated zfs_exporter reports POOL state: health, capacity,
            fragmentation.  This collector reports CACHE behaviour.  Neither
            substitutes for the other, and an earlier revision of this module
            said one superseded the other; see the disabledCollectors block.

            Worth having on a storage host, where ARC hit ratio is what
            explains a slow library on a pool that is healthy and disks that
            are not busy.  Not worth having on a laptop, where the answer is
            usually "the lid was shut".
          '';
        };

        systemd = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Enable node_exporter's `systemd` collector, which exports
            `node_systemd_unit_state` per unit and backs both the
            `SystemdUnitFailed` and `ZedNotRunning` alerts.

            node_exporter's own collector rather than the standalone
            prometheus-systemd-exporter: it is one process instead of two, one
            port instead of two, and it is enough for the two rules that use
            it.  The standalone exporter's extra per-unit CPU/memory/IO
            accounting is not something anything here alerts on.

            Off by default because it is the one collector with a real idle
            cost — it talks to systemd over D-Bus and enumerates every unit on
            every scrape — and because the series count scales with the unit
            count, which is where a small fleet's cardinality actually goes.
          '';
        };

        containers = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Export failed systemd units from inside this machine's
            systemd-nspawn containers, via node_exporter's textfile collector.
            Backs the `ContainerSystemdUnitFailed` alert.

            THE `systemd` COLLECTOR ABOVE DOES NOT COVER THEM. It reads the
            host's own systemd, and every container runs its own init with its
            own unit namespace — so `SystemdUnitFailed` is blind to all of it.
            Which is not theoretical: `soularr.service` in ernst's `arr`
            container failed 1412 times over nine days without ever completing
            a pass, and nothing alerted. It was found by hand, while chasing an
            unrelated host alert.

            Cheap, unlike the `systemd` collector: this exports ONLY failed
            units, so the steady state is zero series. It is a timer on the
            host writing a .prom file, not work done per scrape.
          '';
        };

        coredumps = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Export a rolling one-hour count of coredumps per executable, via
            node_exporter's textfile collector. Backs the
            `ProcessCrashLooping` alert.

            A crashing PROCESS is not a failed UNIT, so nothing else here sees
            it. Kodi aborted four times in six minutes in the couch session on
            2026-09-04 and the role's relaunch loop simply restarted it each
            time; the display manager never restarted and no unit ever entered
            a failed state. The same blindness let a DrKonqi crash loop write
            180363 coredumps — 3 GB — before anybody noticed, and tvheadend
            237, and the two arr downloaders 71 between them.

            Every one of those was found by hand, after the fact, by reading
            `coredumpctl` for an unrelated reason.

            Only executables with a nonzero count are emitted, so the steady
            state is zero series. The query is `--since -1h` against the
            journal, which is time-indexed: 8 ms on ernst.
          '';
        };

        ipv6Guard = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Export a count of IPv6 GLOBAL-scope addresses on this machine, via
            node_exporter's textfile collector. Backs the
            `UnexpectedIPv6GlobalAddress` alert.

            Standing note SN2 decided this fleet is IPv4-only. That decision
            has exactly one fact underneath it — no interface anywhere has a
            global IPv6 address — and until now that fact was established by
            somebody typing `ip -6 addr` and reading the output. It was
            re-measured by hand on 2026-08-25 and again on 2026-09-03, which is
            the tell: a property re-measured by hand is not monitored.

            It matters most on ernst, and specifically after M18. The Traefik
            entryPoints are wildcard listens, so a global address arriving is
            not "an address arrives" — it is every router in the house becoming
            reachable on a second path that does not traverse the UDM-Pro DNAT,
            and therefore does not traverse the `wan` entrypoint that decides
            which two hostnames are public. The firewall bouncer also declares
            `nftables.ipv6.enabled = false`, so there is no `ip6 crowdsec`
            table: over v6 those routers would be reachable AND unbannable.

            M18 disables IPv6 outright inside the Traefik netns, which is the
            real mechanism. This is the tripwire for that mechanism being
            removed, regressing, or being quietly undone by a channel bump —
            and for the ISP starting to hand out a prefix, which is the change
            nobody in the house would be told about.

            Link-local and ULA are deliberately NOT counted. Both are expected:
            every container has a link-local address and M6's own monitoring
            network is a ULA. Counting them would make the steady state
            nonzero, and a nonzero steady state is a threshold nobody dares
            alert on. `scope global` excludes link-local; the ULA prefix is
            filtered explicitly.

            One `ip -6 addr` per run, no network access, sub-millisecond.
          '';
        };

        fritzSatip = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Probe the FRITZ!Box's SAT>IP description from inside the
            `tvheadend` container's network namespace, every minute, via
            node_exporter's textfile collector. Backs the
            `FritzSatipUnreachable` alert.

            WHY, measured on ernst 2026-12-23: on 2026-12-19 at 02:08 the
            onboard I226-V that carries `fritzlan0` logged `PCIe link lost,
            device now detached`. The interface still read UP/LOWER_UP and
            the bridge port still read forwarding, so nothing looked wrong
            at the link level. Tvheadend logged `No route to host` for four
            days, and Kodi only ever said "No free adapter available". It
            was found when somebody tried to watch TV.

            The probe fetches the same URL Tvheadend uses (`--satip_xml`),
            over the same path, so it fails for every cause at once: a
            detached NIC, a pulled cable, the cable in the IPv4-silent guest
            port, the FRITZ!Box powered off. It does this by entering the
            container's netns with the HOST's curl (`nsenter --net`), not with
            `nixos-container run`. That way it needs no tool inside the
            container and opens no login session there every minute.

            ernst only: the FRITZ segment exists only there.
          '';
        };

        podmanHealth = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Export podman containers whose healthcheck reports `unhealthy`,
            BY CONTAINER NAME, via node_exporter's textfile collector. Backs
            the `PodmanContainerUnhealthy` alert.

            WHY, measured on ernst 2026-11-17: CWA's web server deadlocked and
            sat `Up (unhealthy)` for nine hours. The only thing that fired was
            `SystemdUnitFailed` on podman's TRANSIENT healthcheck unit, which
            is named after the 64-hex container ID. The page read
            `d35e68ec…-7746f9d447d63c51.service has failed` and named no
            service at all. That rule now ignores those units, and this reports
            the same fact with the container's name.

            Like `containers`, it exports only the bad case: the steady state is
            an empty file.
          '';
        };

        hba = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Export each mpt3sas SAS HBA's ROC temperature (via `storcli`) and
            its IOC reset count (from sysfs), via node_exporter's textfile
            collector. Backs the `HbaTemperatureHigh`, `HbaResetting` and
            `HbaCollectorFailing` alerts.

            The HBA has no hwmon device. The kernel only logs its temperature
            once the card's own threshold is passed, which is too late. On
            2026-12-04 ernst froze, and after the reset ernst's SAS9305-16i sat
            at 106–112 °C and did 98 fault resets in four hours, with nothing
            here watching it.

            `storcli` is UNFREE, so the machine has to allow it.
          '';
        };

        mailReputation = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Export the two external facts M31's outbound mail depends on —
            forward-confirmed reverse DNS, and DNSBL listing status — via
            node_exporter's textfile collector. Backs the
            `MailReverseDnsBroken`, `MailIpBlocklisted` and
            `MailDnsblCheckUnusable` alerts.

            ── WHY THIS EXISTS, IN THIS REPO'S OWN WORDS ──

            `ipv6Guard` above was written because "a property re-measured by
            hand is not monitored". `docs/guides/mail.md` shipped with a
            **quarterly manual re-check** of exactly two facts, which is the
            same sentence with a longer interval. Both can be lost without
            anybody being told — a PTR to a tariff change or a renumbering, a
            listing to something a neighbour's infected machine does — and in
            both cases the symptom is identical and silent: mail stops being
            accepted, with no error anywhere on this host.

            ── THE CHECK MUST NOT RUN ON THE HOST RESOLVER, AND THAT IS THE
               WHOLE DESIGN ──

            Measured on ernst 2026-10-07:

              host (Technitium)            -> 127.255.255.254
              via the mail container       -> empty

            `127.255.255.254` is Spamhaus REFUSING the query, which they do for
            anything arriving through a large public resolver — and Technitium
            forwards. A naive host-side check reads that as "no answer, so not
            listed" and goes green **permanently**, in exactly the case it was
            built for. So the queries are routed through the mail container's
            kresd, which does its own recursion (`mailserver.localDnsResolver`
            — the same resolver Rspamd scores with, so this measures the path
            that actually matters).

            ── IT CARRIES ITS OWN POSITIVE CONTROL ──

            Every run queries Spamhaus's documented test points before
            trusting its own answer: `2.0.0.127` must come back listed and
            `1.0.0.127` must come back clean. If either fails, the collector
            emits `clanarchy_mail_dnsbl_usable 0` and does NOT emit a
            `listed 0` it cannot stand behind. That is SN3 applied to an
            instrument rather than a target: a refused query and a clean IP
            look identical on the wire, and only the control tells them apart.

            A handful of DNS lookups per run. Default off; ernst sets it.
          '';
        };
      };
    };

    perInstance = {
      settings,
      roles,
      ...
    }: {
      nixosModule = {
        config,
        lib,
        pkgs,
        ...
      }: let
        # Every address permitted to scrape this machine. The zerotier instance is read per
        # server machine (role-level settings access is deprecated in perInstance).
        serverMachines = roles.server.machines or {};
        serverZtIps = lib.filter (v: v != null) (lib.mapAttrsToList
          (name: m: ztIpOf m.settings.zerotierInstance name)
          serverMachines);
        scrapeSources = serverZtIps ++ [monContainerAddr];

        # Under /var/lib, not /run: on a tmpfs the file is absent after boot and the metric
        # silently missing.
        textfileDir = "/var/lib/prometheus-node-exporter-textfile";

        # Deliverability facts of this deployment (also in containers/mail.nix).
        # `reversedIp` is precomputed so a typo fails evaluation.
        mailRep = rec {
          container = "mail";
          publicIp = "78.94.91.74";
          reversedIp = "74.91.94.78";
          expectedPtr = "mail.goclan.org";

          # Only lists that publish the 127.0.0.2 test point: without a positive control a silent
          # list looks clean. UCEPROTECT lists whole ranges and would be permanently red.
          blocklists = [
            "zen.spamhaus.org"
            "b.barracudacentral.org"
            "bl.spamcop.net"
          ];
        };

        # The FRITZ!Box SAT>IP leg (machines/ernst/containers/tvheadend.nix). The container holds
        # the only address on that segment; the host has none on br-fritz by design.
        fritzSatip = {
          container = "tvheadend";
          url = "http://192.168.178.1:49000/satipdesc.xml";
        };

        # FRITZ!Box SAT>IP reachability, from inside the tvheadend container's netns with the host's
        # curl. `up` is emitted on every run, 0 included, and also 0 when the container is not running:
        # TV is dead either way. `tuners` is the frontend count the box advertises (X_SATIPCAP).
        fritzSatipCollector = pkgs.writeShellApplication {
          name = "clanarchy-fritz-satip-collector";
          runtimeInputs = [pkgs.systemd pkgs.util-linux pkgs.curl pkgs.gnugrep pkgs.gnused pkgs.coreutils];
          text = ''
            out=${textfileDir}/fritz-satip.prom
            tmp=$(mktemp "$out.XXXXXX")
            trap 'rm -f "$tmp"' EXIT

            up=0
            tuners=""
            if leader=$(machinectl show ${fritzSatip.container} -p Leader --value 2>/dev/null) \
               && [ -n "$leader" ] && [ "$leader" != 0 ]; then
              # 5 s: a healthy box answers in milliseconds; a dead link fails in ~3 s.
              if xml=$(nsenter --net="/proc/$leader/ns/net" \
                         curl -fsS --max-time 5 ${fritzSatip.url} 2>/dev/null); then
                up=1
                # e.g. `<satip:X_SATIPCAP xmlns:satip="…">DVBC-4</satip:X_SATIPCAP>`, possibly
                # comma-separated ("DVBC-4,DVBT-2"). Sum the counts.
                tuners=$(grep -o 'X_SATIPCAP[^>]*>[^<]*' <<<"$xml" \
                           | sed 's/.*>//' | tr ',' '\n' \
                           | sed -n 's/.*-\([0-9][0-9]*\)$/\1/p' \
                           | paste -sd+ || true)
              fi
            fi

            {
              echo "# HELP clanarchy_fritz_satip_up 1 if the FRITZ!Box SAT>IP description answered from the tvheadend container's network namespace."
              echo "# TYPE clanarchy_fritz_satip_up gauge"
              echo "clanarchy_fritz_satip_up $up"
              if [ -n "$tuners" ]; then
                echo "# HELP clanarchy_fritz_satip_tuners Tuner frontends the FRITZ!Box advertises in X_SATIPCAP."
                echo "# TYPE clanarchy_fritz_satip_tuners gauge"
                echo "clanarchy_fritz_satip_tuners $((tuners))"
              fi
            } > "$tmp"

            chmod 0644 "$tmp"
            mv -f "$tmp" "$out"
            trap - EXIT
          '';
        };

        # Failed units inside the nspawn containers, via `systemctl -M` (no exporter per container).
        # Only failed units are emitted; the steady state is an empty file.
        containerUnitsCollector = pkgs.writeShellApplication {
          name = "clanarchy-container-units-collector";
          runtimeInputs = [pkgs.systemd pkgs.jq pkgs.gawk pkgs.coreutils];
          text = ''
            out=${textfileDir}/container-units.prom
            # Written aside and renamed. node_exporter reads this file
            # whenever a scrape lands, and rename(2) is what stops it from
            # ever seeing a half-written one.
            tmp=$(mktemp "$out.XXXXXX")
            trap 'rm -f "$tmp"' EXIT

            {
              echo "# HELP clanarchy_container_systemd_unit_failed A systemd unit inside an nspawn container is in the failed state."
              echo "# TYPE clanarchy_container_systemd_unit_failed gauge"
            } > "$tmp"

            ok=1
            for c in $(machinectl list --no-legend | awk '{print $1}'); do
              # A container that is starting, stopping or wedged answers
              # nothing. Do not treat that as "no failures" — that is the
              # exact shape of a monitoring blind spot — mark the run bad and
              # let the collector-health metric below carry it.
              if units=$(systemctl -M "$c" list-units --state=failed \
                           --no-legend --plain --no-pager -o json 2>/dev/null); then
                jq -r --arg c "$c" \
                  '.[] | "clanarchy_container_systemd_unit_failed{container=\"\($c)\",name=\"\(.unit)\"} 1"' \
                  <<< "$units" >> "$tmp"
              else
                ok=0
              fi
            done

            # Who watches the watcher. Same argument as the ZedNotRunning
            # rule: the one thing a collector cannot report is its own
            # failure, so it reports its own success and the absence of that
            # is what alerts.
            {
              echo "# HELP clanarchy_container_units_collector_success Whether the last container-unit collection queried every container successfully."
              echo "# TYPE clanarchy_container_units_collector_success gauge"
              echo "clanarchy_container_units_collector_success $ok"
            } >> "$tmp"

            chmod 0644 "$tmp"
            mv -f "$tmp" "$out"
            trap - EXIT
          '';
        };

        # Coredumps in the last hour per executable, from the journal (the coredump directory is
        # vacuumed during a crash loop).
        # Unhealthy podman containers by name. Both scripts fail the unit on error, which
        # SystemdUnitFailed reports.
        podmanHealthCollector = pkgs.writeShellApplication {
          name = "clanarchy-podman-health-collector";
          runtimeInputs = [config.virtualisation.podman.package pkgs.coreutils];
          text = ''
            out=${textfileDir}/podman-health.prom
            tmp=$(mktemp "$out.XXXXXX")
            trap 'rm -f "$tmp"' EXIT

            names=$(podman ps --filter health=unhealthy --format '{{.Names}}')
            {
              echo "# HELP clanarchy_podman_container_unhealthy A podman container's healthcheck reports unhealthy."
              echo "# TYPE clanarchy_podman_container_unhealthy gauge"
              for n in $names; do
                echo "clanarchy_podman_container_unhealthy{container=\"$n\"} 1"
              done
            } > "$tmp"

            chmod 0644 "$tmp"
            mv -f "$tmp" "$out"
            trap - EXIT
          '';
        };

        coredumpCollector = pkgs.writeShellApplication {
          name = "clanarchy-coredump-collector";
          runtimeInputs = [pkgs.systemd pkgs.jq pkgs.coreutils];
          text = ''
            out=${textfileDir}/coredumps.prom
            tmp=$(mktemp "$out.XXXXXX")
            trap 'rm -f "$tmp"' EXIT

            {
              echo "# HELP clanarchy_coredumps_recent Coredumps written in the last hour, by executable and signal."
              echo "# TYPE clanarchy_coredumps_recent gauge"

              journalctl -t systemd-coredump --since "-1h" -o json \
                --output-fields=COREDUMP_EXE,COREDUMP_SIGNAL_NAME 2>/dev/null \
                | jq -r -s '
                    map(select(.COREDUMP_EXE))
                    | group_by([.COREDUMP_EXE, .COREDUMP_SIGNAL_NAME])
                    | .[]
                    | "clanarchy_coredumps_recent{exe="
                      + ((.[0].COREDUMP_EXE | split("/") | last) | @json)
                      + ",signal="
                      + ((.[0].COREDUMP_SIGNAL_NAME // "unknown") | @json)
                      + "} " + (length | tostring)
                  '
            } > "$tmp"

            chmod 0644 "$tmp"
            mv -f "$tmp" "$out"
            trap - EXIT
          '';
        };

        # SAS HBA temperature and fault resets. `clanarchy_hba_collector_success` is 0 unless
        # storcli answered for every controller.
        hbaCollector = pkgs.writeShellApplication {
          name = "clanarchy-hba-collector";
          runtimeInputs = [pkgs.storcli pkgs.jq pkgs.coreutils pkgs.gnugrep];
          text = ''
            out=${textfileDir}/hba.prom
            tmp=$(mktemp "$out.XXXXXX")
            trap 'rm -f "$tmp"' EXIT

            temps=""
            ok=0
            # `nolog`: storcli otherwise writes storcli.log into the cwd.
            if json=$(storcli64 /call show temperature J nolog 2>/dev/null); then
              temps=$(jq -r '
                .Controllers[]
                | select(."Command Status".Status == "Success")
                | ."Command Status".Controller as $c
                | ."Response Data"."Controller Properties"[]
                | select(.Ctrl_Prop | startswith("ROC temperature"))
                | select(.Value | test("^[0-9]+$"))
                | "clanarchy_hba_temperature_celsius{controller=\"\($c)\"} \(.Value)"
              ' <<<"$json" || true)
              listed=$(jq '[.Controllers[]] | length' <<<"$json" || echo 0)
              got=$(grep -c . <<<"$temps" || true)
              if [ "$listed" -gt 0 ] && [ "$got" -eq "$listed" ]; then ok=1; fi
            fi

            {
              echo "# HELP clanarchy_hba_temperature_celsius SAS HBA ROC temperature, as reported by storcli."
              echo "# TYPE clanarchy_hba_temperature_celsius gauge"
              if [ -n "$temps" ]; then echo "$temps"; fi

              echo "# HELP clanarchy_hba_ioc_resets_total IOC (controller firmware) resets since the mpt3sas driver loaded."
              echo "# TYPE clanarchy_hba_ioc_resets_total counter"
              for h in /sys/class/scsi_host/host*; do
                [ "$(cat "$h/proc_name" 2>/dev/null)" = mpt3sas ] || continue
                echo "clanarchy_hba_ioc_resets_total{host=\"''${h##*/}\",board=\"$(cat "$h/board_name")\"} $(cat "$h/ioc_reset_count")"
              done

              echo "# HELP clanarchy_hba_collector_success 1 if storcli returned a temperature for every controller it listed."
              echo "# TYPE clanarchy_hba_collector_success gauge"
              echo "clanarchy_hba_collector_success $ok"
            } > "$tmp"

            chmod 0644 "$tmp"
            mv -f "$tmp" "$out"
            trap - EXIT
          '';
        };

        # IPv6 global-scope addresses, ULA prefixes (monitoring, ZeroTier) excluded.
        # Emitted unconditionally, zero included: an absent series would hide a dead collector.
        ipv6GuardCollector = pkgs.writeShellApplication {
          name = "clanarchy-ipv6-guard-collector";
          runtimeInputs = [pkgs.iproute2 pkgs.gnugrep pkgs.coreutils];
          text = ''
            out=${textfileDir}/ipv6-guard.prom
            tmp=$(mktemp "$out.XXXXXX")
            trap 'rm -f "$tmp"' EXIT

            # fd00::/8 is ULA. Matching on the first two hex digits covers
            # both fdca: (M6's monitoring net) and fdda: (ZeroTier) without
            # naming either, so a new ULA does not become a false alarm.
            #
            # `grep -vc` and not `grep -v | wc -l`, because SC2126 is an
            # error under writeShellApplication's lint pass and fails the
            # DERIVATION rather than the run. (Do not open a comment line
            # here with the linter's own name: it is read as a directive and
            # SC1072 fails the build too. Both of these were found by
            # BUILDING, which `nix eval` does not do.)
            #
            # The count still reaches stdout when it is zero — grep prints
            # "0" and then exits 1 — so `|| true` is load-bearing under
            # `set -o pipefail`, and zero is the GOOD case.
            n=$(ip -6 -o addr show scope global 2>/dev/null \
                  | grep -vciE 'inet6 f[cd][0-9a-f]{2}:' || true)

            {
              echo "# HELP clanarchy_ipv6_global_addresses IPv6 global-scope addresses present, excluding ULA. SN2 expects zero."
              echo "# TYPE clanarchy_ipv6_global_addresses gauge"
              echo "clanarchy_ipv6_global_addresses ''${n:-0}"
            } > "$tmp"

            chmod 0644 "$tmp"
            mv -f "$tmp" "$out"
            trap - EXIT
          '';
        };

        # Mail reputation checks; zeros are emitted too. Every query goes through the mail
        # container's resolver (Spamhaus refuses forwarded queries, which would read as clean).
        # `nixos-container run`, not `systemd-run --machine`: the latter leaves failed transient
        # units behind and trips ContainerSystemdUnitFailed.
        mailReputationCollector = pkgs.writeShellApplication {
          name = "clanarchy-mail-reputation-collector";
          runtimeInputs = [pkgs.coreutils pkgs.gnused pkgs.gnugrep];
          text = ''
            out=${textfileDir}/mail-reputation.prom
            tmp=$(mktemp "$out.XXXXXX")
            trap 'rm -f "$tmp"' EXIT

            ip=${mailRep.publicIp}
            want=${mailRep.expectedPtr}
            rev=${mailRep.reversedIp}

            # One place that knows how to ask, so the host resolver cannot
            # creep back in via a later edit.
            #
            # ABSOLUTE PATH, not a runtimeInput: `nixos-container` is built
            # by the containers module into the system profile, not exposed
            # as a package this file could add to `runtimeInputs`.
            # writeShellApplication prepends to PATH rather than replacing
            # it, so the ambient one would usually work — but "usually" is
            # the wrong guarantee for the command every single metric here
            # depends on, and this is the exact string the hardened probe
            # was measured with on 2026-10-07.
            #
            # `dig` resolves inside the container, where M31 puts it.
            q() { /run/current-system/sw/bin/nixos-container run ${mailRep.container} -- dig +short +time=5 +tries=2 "$@" 2>/dev/null || true; }

            ##############################################################
            # Forward-confirmed reverse DNS.  BOTH directions must agree —
            # a PTR alone proves nothing, because anyone can point a PTR at
            # a name they do not control.  Receivers check the pair.
            ##############################################################
            ptr=$(q -x "$ip" | sed 's/\.$//' | head -1)
            fwd=$(q A "$want" | head -1)
            fcrdns=0
            if [ "$ptr" = "$want" ] && [ "$fwd" = "$ip" ]; then fcrdns=1; fi

            {
              echo "# HELP clanarchy_mail_fcrdns_ok Forward-confirmed reverse DNS for the mail sender address. 1 is healthy."
              echo "# TYPE clanarchy_mail_fcrdns_ok gauge"
              echo "clanarchy_mail_fcrdns_ok $fcrdns"
            } > "$tmp"

            ##############################################################
            # DNSBLs, each gated on its own positive control.
            #
            # 127.0.0.2 is the address every DNSBL in this list publishes as
            # permanently listed, and 127.0.0.1 as permanently clean.  If a
            # list does not answer correctly for BOTH, it is not answering
            # for us either, and `listed` is not emitted at all — only
            # `usable 0`.  Emitting `listed 0` from a refused query is the
            # precise failure this whole collector was written to avoid.
            ##############################################################
            # Grouped, not four `>>` in a row: writeShellApplication's lint
            # pass treats SC2129 as an error and fails the DERIVATION, which
            # `nix eval` does not surface — ipv6-guard's comment above
            # records the same lesson about SC2126.
            {
              echo "# HELP clanarchy_mail_dnsbl_usable DNSBL answered its own test points correctly this run. 1 is healthy."
              echo "# TYPE clanarchy_mail_dnsbl_usable gauge"
              echo "# HELP clanarchy_mail_dnsbl_listed Our public IP is listed on this DNSBL. 0 is healthy."
              echo "# TYPE clanarchy_mail_dnsbl_listed gauge"
            } >> "$tmp"

            for bl in ${lib.concatStringsSep " " mailRep.blocklists}; do
              pos=$(q "2.0.0.127.$bl" | grep -c '^127\.' || true)
              neg=$(q "1.0.0.127.$bl" | grep -c '^127\.' || true)

              if [ "''${pos:-0}" -ge 1 ] && [ "''${neg:-0}" -eq 0 ]; then
                echo "clanarchy_mail_dnsbl_usable{list=\"$bl\"} 1" >> "$tmp"
                hit=$(q "$rev.$bl" | grep -c '^127\.' || true)
                if [ "''${hit:-0}" -ge 1 ]; then
                  echo "clanarchy_mail_dnsbl_listed{list=\"$bl\"} 1" >> "$tmp"
                else
                  echo "clanarchy_mail_dnsbl_listed{list=\"$bl\"} 0" >> "$tmp"
                fi
              else
                echo "clanarchy_mail_dnsbl_usable{list=\"$bl\"} 0" >> "$tmp"
              fi
            done

            chmod 0644 "$tmp"
            mv -f "$tmp" "$out"
            trap - EXIT
          '';
        };

        # Ports this machine actually exposes.
        exposedPorts =
          [ports.node]
          ++ lib.optional settings.exporters.zfs ports.zfs
          ++ lib.optional settings.exporters.smartctl ports.smartctl;
      in {
        # node_exporter on [::]: ZeroTier is IPv6 only; v4-mapped connections still work.
        services.prometheus.exporters.node = {
          enable = true;
          listenAddress = "[::]";
          port = ports.node;

          # Restricted below with ip6tables.
          openFirewall = false;

          enabledCollectors = lib.optional settings.exporters.systemd "systemd";

          # Collectors nothing here reads are off. `zfs` (ARC statistics) is on for ernst only.
          disabledCollectors =
            [
              "arp"
              "btrfs"
              "dmi"
              "edac"
              "entropy"
              "fibrechannel"
              "infiniband"
              "ipvs"
              "mdadm"
              "nfs"
              "nfsd"
              "nvme"
              "rapl"
              "selinux"
              "softnet"
              "tapestats"
              "thermal_zone"
              "xfs"
            ]
            ++ lib.optional (!settings.exporters.arc) "zfs";

          # One flag serves every textfile feeder; set if any of them is enabled.
          extraFlags =
            lib.optional
            (settings.exporters.containers
              || settings.exporters.coredumps
              || settings.exporters.ipv6Guard
              || settings.exporters.mailReputation
              || settings.exporters.podmanHealth
              || settings.exporters.hba
              || settings.exporters.fritzSatip)
            "--collector.textfile.directory=${textfileDir}";
        };

        # A host timer, not an exporter per container. Every minute, because the textfile
        # collector only reads what is already there.
        systemd.tmpfiles.rules =
          lib.optional
          (settings.exporters.containers
            || settings.exporters.coredumps
            || settings.exporters.ipv6Guard
            || settings.exporters.mailReputation
            || settings.exporters.podmanHealth
            || settings.exporters.hba
            || settings.exporters.fritzSatip)
          "d ${textfileDir} 0755 root root -";

        systemd.services.clanarchy-container-units = lib.mkIf settings.exporters.containers {
          description = "Collect failed systemd units from nspawn containers";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe containerUnitsCollector;
            # Talks to machined and to each container's init over D-Bus,
            # and writes one file. It needs no network and no devices.
            PrivateNetwork = true;
            PrivateDevices = true;
            ProtectHome = true;
            ProtectSystem = "strict";
            ReadWritePaths = [textfileDir];
            NoNewPrivileges = true;
          };
        };

        systemd.timers.clanarchy-container-units = lib.mkIf settings.exporters.containers {
          description = "Collect failed nspawn container units every minute";
          wantedBy = ["timers.target"];
          timerConfig = {
            OnBootSec = "2m";
            OnUnitActiveSec = "1m";
            # No Persistent: the next run supersedes a missed one.
          };
        };

        systemd.services.clanarchy-podman-health = lib.mkIf settings.exporters.podmanHealth {
          description = "Collect unhealthy podman containers for node_exporter";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe podmanHealthCollector;
            # `podman ps` takes storage and libpod locks: those trees and /run/lock stay writable.
            PrivateNetwork = true;
            ProtectHome = true;
            ProtectSystem = "strict";
            ReadWritePaths = [
              textfileDir
              "/var/lib/containers"
              "/run/containers"
              "/run/libpod"
              "/run/lock"
            ];
            NoNewPrivileges = true;
          };
        };

        systemd.timers.clanarchy-podman-health = lib.mkIf settings.exporters.podmanHealth {
          description = "Collect unhealthy podman containers every minute";
          wantedBy = ["timers.target"];
          timerConfig = {
            OnBootSec = "2m";
            OnUnitActiveSec = "1m";
          };
        };

        systemd.services.clanarchy-coredumps = lib.mkIf settings.exporters.coredumps {
          description = "Collect recent coredump counts for node_exporter";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe coredumpCollector;
            # Reads the journal and writes one file.
            PrivateNetwork = true;
            PrivateDevices = true;
            ProtectHome = true;
            ProtectSystem = "strict";
            ReadWritePaths = [textfileDir];
            NoNewPrivileges = true;
          };
        };

        systemd.timers.clanarchy-coredumps = lib.mkIf settings.exporters.coredumps {
          description = "Collect recent coredump counts every minute";
          wantedBy = ["timers.target"];
          timerConfig = {
            OnBootSec = "2m";
            OnUnitActiveSec = "1m";
          };
        };

        systemd.services.clanarchy-hba = lib.mkIf settings.exporters.hba {
          description = "Collect SAS HBA temperature and resets for node_exporter";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe hbaCollector;
            # storcli talks to the card through /dev/mpt3ctl (the ioctl node)
            # and reads sysfs; it needs no network.
            PrivateNetwork = true;
            DevicePolicy = "closed";
            DeviceAllow = ["/dev/mpt3ctl rw" "/dev/mpt2ctl rw"];
            PrivateTmp = true;
            ProtectHome = true;
            ProtectSystem = "strict";
            ReadWritePaths = [textfileDir];
            NoNewPrivileges = true;
          };
        };

        systemd.timers.clanarchy-hba = lib.mkIf settings.exporters.hba {
          description = "Collect SAS HBA temperature and resets every minute";
          wantedBy = ["timers.target"];
          timerConfig = {
            OnBootSec = "1m";
            OnUnitActiveSec = "1m";
          };
        };

        systemd.services.clanarchy-fritz-satip = lib.mkIf settings.exporters.fritzSatip {
          description = "Probe the FRITZ!Box SAT>IP link from the tvheadend container for node_exporter";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe fritzSatipCollector;
            # Not PrivateNetwork: it joins the container's netns via /proc/<leader>/ns/net, which
            # needs the host's /proc and CAP_SYS_ADMIN (it runs as root).
            PrivateDevices = true;
            ProtectHome = true;
            ProtectSystem = "strict";
            ReadWritePaths = [textfileDir];
            NoNewPrivileges = true;
          };
        };

        systemd.timers.clanarchy-fritz-satip = lib.mkIf settings.exporters.fritzSatip {
          description = "Probe the FRITZ!Box SAT>IP link every minute";
          wantedBy = ["timers.target"];
          timerConfig = {
            OnBootSec = "3m";
            OnUnitActiveSec = "1m";
          };
        };

        systemd.services.clanarchy-ipv6-guard = lib.mkIf settings.exporters.ipv6Guard {
          description = "Collect IPv6 global-address count for node_exporter";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe ipv6GuardCollector;
            # Not PrivateNetwork: it reads the network configuration and would report zero forever.
            PrivateDevices = true;
            ProtectHome = true;
            ProtectSystem = "strict";
            ReadWritePaths = [textfileDir];
            NoNewPrivileges = true;
          };
        };

        systemd.timers.clanarchy-ipv6-guard = lib.mkIf settings.exporters.ipv6Guard {
          description = "Check for unexpected IPv6 global addresses every 5 minutes";
          wantedBy = ["timers.target"];
          timerConfig = {
            OnBootSec = "2m";
            # Five minutes: a delegated prefix changes rarely and the alert waits 15m anyway.
            OnUnitActiveSec = "5m";
          };
        };

        systemd.services.clanarchy-mail-reputation = lib.mkIf settings.exporters.mailReputation {
          description = "Collect mail FCrDNS and DNSBL status for node_exporter";
          # Queries go through the container's resolver, so it must be up.
          after = ["container@${mailRep.container}.service"];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe mailReputationCollector;
            # Not PrivateNetwork (it is all network) and not PrivateDevices (`nixos-container run`
            # needs /dev/ptmx).
            ProtectHome = true;
            ProtectSystem = "strict";
            ReadWritePaths = [textfileDir];
            NoNewPrivileges = true;
          };
        };

        systemd.timers.clanarchy-mail-reputation = lib.mkIf settings.exporters.mailReputation {
          description = "Check mail reverse DNS and blocklist status twice daily";
          wantedBy = ["timers.target"];
          timerConfig = {
            # Twice a day: these are third-party nameservers, and the alert has a 6h `for`.
            OnBootSec = "10m";
            OnUnitActiveSec = "12h";
            RandomizedDelaySec = "30m";
          };
        };

        # zfs_exporter: pool health, capacity, fragmentation.
        services.prometheus.exporters.zfs = lib.mkIf settings.exporters.zfs {
          enable = true;
          listenAddress = "[::]";
          port = ports.zfs;
          openFirewall = false;
        };

        # smartctl_exporter. `devices` empty so it autodiscovers: /dev/sd* names behind the HBA
        # are not stable across reboots.
        services.prometheus.exporters.smartctl = lib.mkIf settings.exporters.smartctl {
          enable = true;
          listenAddress = "[::]";
          port = ports.smartctl;
          openFirewall = false;

          # 0.15.0 emits SCSI metrics it never declares, so one SAS disk turns every scrape into a
          # 500 (upstream #406, fix in PR #397), applied by the overlay below.
        };

        # An overlay because the exporter module has no `package` option. Drop it when nixpkgs
        # ships the fix; the build fails once the patch no longer applies.
        nixpkgs.overlays = lib.mkIf settings.exporters.smartctl [
          (_final: prev: {
            prometheus-smartctl-exporter = prev.prometheus-smartctl-exporter.overrideAttrs (old: {
              patches = (old.patches or []) ++ [./patches/smartctl-exporter-scsi-descriptors.patch];
            });
          })
        ];

        # The scrape ACL: one accept per (source, port), appended to nixos-fw before the refuse.
        # If `up` is 0 for an awake machine: ip6tables -L nixos-fw -n --line-numbers | grep 9100
        networking.firewall.extraCommands =
          lib.concatMapStrings (
            src:
              lib.concatMapStrings (port: ''
                ip6tables -A nixos-fw -p tcp -s ${src}/128 --dport ${toString port} -j nixos-fw-accept
              '')
              exposedPorts
          )
          scrapeSources;

        warnings = lib.optional (serverZtIps == [] && serverMachines != {}) ''
          @clanarchy/monitoring: no ZeroTier address is known for the machine
          holding roles.server, so nothing is permitted to scrape this host.
          Run `clan vars generate <server machine>` and re-deploy.
        '';
      };
    };
  };

  # roles.server: the machine that runs the stack.
  roles.server = {
    description = "Runs Prometheus, Alertmanager and Grafana in one nspawn container.";

    interface.options = {
      mac = lib.mkOption {
        type = lib.types.str;
        example = "02:00:00:90:00:06";
        description = ''
          Guest-side MAC for the container's eth0, and the address the DHCP
          reservation keys on.  Never the host-side vb-* veth.

          Allocated in machines/ernst/allocations.nix.
        '';
      };

      stateDir = lib.mkOption {
        type = lib.types.path;
        default = "/srv/state/monitoring";
        description = ''
          Host path holding the Prometheus TSDB and Grafana's database.  Must
          be on a filesystem that does NOT roll back (invariant #7).
        '';
      };

      domain = lib.mkOption {
        type = lib.types.str;
        default = "goclan.org";
        description = "Public zone; Grafana is served at grafana.<domain> through Traefik.";
      };

      proxyAddress = lib.mkOption {
        type = lib.types.str;
        example = "10.0.90.12";
        description = ''
          The reverse proxy's address on the Services VLAN.  The ONLY source
          permitted to reach Grafana's port, and the address Traefik's metrics
          endpoint is scraped at.  Backend bypass hardening, mechanism (a) —
          the argument is in machines/ernst/containers/traefik.nix.
        '';
      };

      # Optional scrape targets: each has an address that defaults to "" and disables its job.
      # None carries an alert (InstanceDown keys on always_on, a machine-only label).
      # UniFi goes through unpoller in the container.
      unifi = {
        url = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "https://10.0.90.1";
          description = "The UniFi controller (the UDM Pro). Empty disables the `unifi` job and its password prompt.";
        };
        user = lib.mkOption {
          type = lib.types.str;
          default = "unpoller";
          description = ''
            A LOCAL, view-only UniFi account made for this (UniFi OS → Admins
            & Users → Create, "Restrict to local access only", role Network:
            View Only). Its password is the `unifi-unpoller` prompt.
          '';
        };
      };

      mediaStack = {
        arrAddress = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "10.0.90.13";
          description = ''
            Address of the *arr container on the Services VLAN.  Empty disables
            the `scraparr` job.

            Scraparr is ONE exporter covering Sonarr, Radarr, Prowlarr, Bazarr
            and Jellyseerr — see the rejection of Exportarr recorded in
            machines/ernst/containers/arr/.  Its port must additionally be
            source-restricted to THIS container's address on the far end;
            adding the target here alone produces a job that times out.
          '';
        };

        scraparrPort = lib.mkOption {
          type = lib.types.port;
          default = 7100;
          description = "Scraparr's listener (its own upstream default).";
        };

        jellyfinAddress = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "10.0.90.10";
          description = ''
            Address of the Jellyfin container on the Services VLAN.  Empty
            disables the `jellyfin` job.

            NO EXPORTER.  Jellyfin serves Prometheus metrics natively — 10.11.x
            ships prometheus-net — so this scrapes the application directly.
            Do not add an exporter for it.

            The endpoint is gated on `EnableMetrics` in Jellyfin's own
            system.xml, which is a dashboard setting and therefore a manual
            step; until it is on, this job reports up=0.  See the note beside
            services.jellyfin in machines/ernst/containers/jellyfin.nix.
          '';
        };

        jellyfinPort = lib.mkOption {
          type = lib.types.port;
          default = 8096;
          description = ''
            Jellyfin's HTTP port.  Metrics share it with the media API rather
            than getting a listener of their own, which is why permitting this
            scrape necessarily permits more than a scrape — stated plainly in
            the firewall block of containers/jellyfin.nix.
          '';
        };

        immichAddress = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "10.0.90.25";
          description = ''
            Address of the Immich container on the Services VLAN (M22).  Empty
            disables the `immich` job.

            NO EXPORTER.  Immich serves Prometheus metrics natively when
            `IMMICH_TELEMETRY_INCLUDE` is set, which
            machines/ernst/containers/immich.nix does.

            ── THIS TARGET IS UNVERIFIED AND MUST NOT BE REPORTED AS WORKING
            UNTIL SOMEBODY LOOKS ──

            The port and the enabling variable were read off the BUILT server
            (`IMMICH_API_METRICS_PORT || 8081`, and the env-var table that
            declares `IMMICH_TELEMETRY_INCLUDE`), not measured against a
            running instance.  That is exactly the evidence M13 had for
            Ollama's metrics endpoint, which then answered 404 — so M13 shipped
            three media-stack targets instead of four and said why.

            The M22 test plan checks for `immich_*` series in Prometheus after
            deploy.  If the endpoint does not answer, DELETE THIS JOB and
            record that it does not exist, rather than leaving a target at
            up=0 that reads as an outage.  A broken instrument is
            indistinguishable from a bad result — see standing note SN3.
          '';
        };

        immichMetricsPort = lib.mkOption {
          type = lib.types.port;
          default = 8081;
          description = ''
            Immich's API-metrics listener.

            A SEPARATE PORT FROM THE APPLICATION, unlike Jellyfin's and
            Navidrome's, which is the one genuinely good thing about this
            target: permitting the scrape permits a scrape and nothing else.
            The container firewall admits the monitoring container on this port
            and Traefik on 2283, and the two sets do not overlap.

            Immich runs a SECOND metrics listener on 8082
            (`IMMICH_MICROSERVICES_METRICS_PORT`) from the same process, for
            the background-job workers.  It is deliberately not scraped or
            firewalled: one target per service until there is a question the
            first one cannot answer.
          '';
        };

        minifluxAddress = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "10.0.90.28";
          description = ''
            Address of the Miniflux container on the Services VLAN (M27).
            Empty disables the `miniflux` job.

            NO EXPORTER.  Miniflux serves a genuine OpenMetrics exposition on
            its own HTTP port when `METRICS_COLLECTOR=1`, which
            machines/ernst/containers/miniflux.nix sets.

            ── TWO GATES, NOT ONE, AND THE SECOND IS INSIDE THE APPLICATION ──

            The container firewall must admit this container (it does), AND
            Miniflux's own `METRICS_ALLOWED_NETWORKS` must name it.  That
            setting defaults to 127.0.0.1/8, so with only the firewall opened
            the scrape is refused BY MINIFLUX, the job reads up=0, and nothing
            in the container's log says why.  Both halves are set together in
            containers/miniflux.nix; if this job ever goes red, check the
            second one before the first.

            THIS IS THE FIRST REAL APPLICATION TARGET ADDED SINCE M19, and
            that is worth noting because the three services before it —
            Nextcloud, Home Assistant and Karakeep — each got a written
            explanation of why they CANNOT have one instead.  Miniflux is the
            case where the endpoint genuinely exists.
          '';
        };

        minifluxPort = lib.mkOption {
          type = lib.types.port;
          default = 8080;
          description = ''
            Miniflux's HTTP port.  Metrics share it with the application and
            with the reader APIs rather than getting a listener of their own —
            Jellyfin's situation rather than Immich's — which is why
            `METRICS_ALLOWED_NETWORKS` matters: it is what makes permitting
            this scrape not also permit reading somebody's feeds.
          '';
        };

        mailAddress = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "10.0.90.31";
          description = ''
            Address of the mail container on the Services VLAN (M31).
            Empty disables the `mail` job.

            AN EXPORTER, unlike Miniflux and Navidrome —
            `prometheus-postfix-exporter`, a sidecar in the same container.
            Postfix has no metrics endpoint of its own; the exporter reads the
            journal for delivery outcomes and stats the `showq` socket for the
            queue.

            ── WHY THIS ONE CLEARS SN3 WHEN NEXTCLOUD, HOME ASSISTANT AND
               KARAKEEP EACH GOT A WRITTEN REFUSAL ──

            SN3's test is whether a job can say anything a failed-unit alert
            cannot.  For those three it could not, so the honest move was no
            job.  Here it plainly can: QUEUE DEPTH AND DEFERRAL AGE ARE
            INVISIBLE TO systemd.  A mail server whose queue is filling
            because a receiver started deferring — which on ernst's
            residential IP with an unsettable PTR is the EXPECTED failure, not
            a hypothetical one (see containers/mail.nix's header) — is
            `active (running)` throughout, and every unit-state signal this
            module has reads green while mail silently stops arriving.

            That is also the whole answer to "why not just alert on the unit":
            the interesting failure never touches the unit.

            ONE GATE, NOT TWO.  Unlike Miniflux there is no second
            application-side allowlist to forget — the container firewall's
            single accept rule for this address is the entire boundary.  Note
            that the exporter is the ONLY port in that container bounded by a
            peer list; :25, :465, :993 and :4190 deliberately answer the whole
            internet, so a reader checking that firewall should not read the
            open ports as a mistake.
          '';
        };

        mailPort = lib.mkOption {
          type = lib.types.port;
          default = 9154;
          description = ''
            `prometheus-postfix-exporter`'s upstream default port.

            Its own listener, not shared with anything — Immich's situation
            rather than Miniflux's — because the exporter is a separate
            process from every daemon in that container.  There is no mail
            protocol on this port and nothing here is reachable from the WAN.
          '';
        };

        navidromeAddress = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "10.0.90.13";
          description = ''
            Address of the container running Navidrome on the Services VLAN.
            Empty disables the `navidrome` job.

            THE SAME ADDRESS AS `arrAddress` in this deployment — Navidrome is
            a unit inside the arr container, not a container of its own — but
            it is a SEPARATE option because that is a placement decision and
            not a property of the module.  A fleet that moved Navidrome
            somewhere else should not have to move the *arr with it.

            NO EXPORTER.  Navidrome serves Prometheus metrics natively when
            `Prometheus.Enabled` is set.

            THIS TARGET IS AUTHENTICATED, and it is the only one here that is.
            The endpoint demands HTTP Basic as user `navidrome` — measured
            against 0.63.2, which answers 401 without credentials and 200 with
            them — because the metrics ride the ORDINARY application port
            rather than a separate listener. So `navidromeMetricsPasswordFile`
            below is not optional: without it the job authenticates as nobody
            and reports up=0 with a 401, which looks exactly like the service
            being down.
          '';
        };

        navidromePort = lib.mkOption {
          type = lib.types.port;
          default = 4533;
          description = ''
            Navidrome's HTTP port.  Metrics share it with the Subsonic API and
            the web UI rather than getting a listener of their own, which is
            why permitting this scrape necessarily permits more than a scrape
            — the same trade containers/jellyfin.nix states plainly for its
            own metrics endpoint.
          '';
        };

        navidromeMetricsPasswordFile = lib.mkOption {
          type = lib.types.nullOr lib.types.path;
          default = null;
          example = "/run/monitoring-secrets/navidrome-metrics-password";
          description = ''
            Path INSIDE the monitoring container to a file containing the bare
            Navidrome metrics password, for Prometheus' `basic_auth`.

            BARE VALUE, NOT `KEY=value`.  Prometheus reads the file's entire
            contents as the password, so a systemd-style environment file
            would authenticate as the literal string
            `ND_PROMETHEUS_PASSWORD=…`.  The generator in
            machines/ernst/containers/arr/ emits both forms from one
            secret for exactly this reason — `metrics.env` for Navidrome's
            EnvironmentFile and `password` for this.

            Null while `navidromeAddress` is set produces a job with no
            credentials, which will 401.  That combination is rejected by an
            assertion rather than deployed, because the failure presents as
            the service being down.
          '';
        };

        homeAssistantAddress = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "10.0.90.27";
          description = ''
            Address of the Home Assistant guest (@clanarchy/haos) on the
            Services VLAN.  Empty disables the `homeassistant` job.

            AUTHENTICATED, like Navidrome: /api/prometheus wants a bearer
            token, a long-lived access token created in the HA UI and held by
            the `haos-<name>-metrics` generator.  The guest side also needs
            `prometheus:` in its configuration.yaml, and the bridge filter in
            front of the guest needs this container's address in the NIC's
            `allowFrom` — three acts, and the job is `up == 0` until all three
            are done.
          '';
        };

        homeAssistantPort = lib.mkOption {
          type = lib.types.port;
          default = 8123;
          description = "Home Assistant's HTTP port; the metrics ride the application port. Always 8123 under HAOS.";
        };

        jellyfinApiKeyGenerator = lib.mkOption {
          type = lib.types.str;
          default = "jellyfin-metrics";
          description = ''
            Name of the clan vars generator holding a Jellyfin API key (file
            `api-key`) for the `jellyfin-api` job: what is playing, how, and
            the library's size, which Jellyfin's own /metrics does not say.
            machines/ernst/containers/jellyfin.nix declares it. The job runs
            whenever `jellyfinAddress` is set; without the key it reports
            jellyfin_up 0.
          '';
        };

        homeAssistantTokenGenerator = lib.mkOption {
          type = lib.types.str;
          default = "haos-hass-metrics";
          description = ''
            Name of the clan vars generator holding the bearer token (file
            `token`).  @clanarchy/haos declares it as `haos-<name>-metrics`
            when that instance's `metrics.enable` is set.
          '';
        };

        qbittorrentAddress = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "10.0.90.11";
          description = ''
            Address of the qBittorrent guest on the Services VLAN.  Empty
            disables the `qbittorrent` job.

            NOTE WHERE THIS ONE LIVES: it is inside M3's VPN microvm — a guest
            with its own kernel, not a container — so the exporter runs behind
            the same killswitch as the client it reads.  The scrape path is
            nonetheless the same VLAN-90 layer-2 hop the *arr use.
          '';
        };

        qbittorrentExporterPort = lib.mkOption {
          type = lib.types.port;
          default = 8000;
          description = "prometheus-qbittorrent-exporter's listener (its own default).";
        };
      };

      # Authelia: a scrape target and Grafana's OIDC issuer; either can be left off.
      authelia = {
        address = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "10.0.90.15";
          description = ''
            Address of the Authelia container on the Services VLAN.  Empty
            disables the scrape job entirely.

            Worth scraping specifically because of what M7 did: an Authelia
            that is down is every admin UI in the house being down, and an
            identity provider nobody watches is the thing that fails silently.
          '';
        };

        metricsPort = lib.mkOption {
          type = lib.types.port;
          default = 9959;
          description = "Authelia's telemetry listener (its own upstream default).";
        };

        oidc = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Point Grafana's generic_oauth provider at an OIDC issuer.

              Grafana's LOCAL admin account stays enabled either way — see the
              break-glass note beside services.grafana below.  This adds a
              second way in; it does not remove the first.
            '';
          };

          issuerUrl = lib.mkOption {
            type = lib.types.str;
            default = "";
            example = "https://auth.goclan.org";
            description = "Issuer base URL, no trailing slash.  Required when oidc.enable is set.";
          };

          clientId = lib.mkOption {
            type = lib.types.str;
            default = "grafana";
            description = "OIDC client id.  Must match the client block on the issuer.";
          };

          secretGenerator = lib.mkOption {
            type = lib.types.str;
            default = "authelia-oidc";
            description = ''
              Name of the clan vars generator holding the client secret, and
              the file inside it, as `secretFile`.

              Named rather than imported: the generator is owned by whichever
              module declares the identity provider (on ernst that is
              machines/ernst/containers/authelia.nix), and it emits the
              PLAINTEXT half here and the hashed half there in one run, so the
              two cannot drift.
            '';
          };

          secretFile = lib.mkOption {
            type = lib.types.str;
            default = "grafana-client-secret";
            description = "File name inside secretGenerator holding the plaintext client secret.";
          };

          adminGroup = lib.mkOption {
            type = lib.types.str;
            default = "admins";
            description = ''
              Group in the `groups` claim that maps to Grafana's Admin role.
              Everyone else who gets through forward-auth lands on Viewer.
            '';
          };
        };
      };

      # CrowdSec runs inside the Traefik container's netns, so the address is Traefik's.
      crowdsec = {
        address = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "10.0.90.12";
          description = ''
            Address of the CrowdSec agent's Prometheus listener.  Empty
            disables the scrape job AND the ExposedAndUnprotected alert.

            Normally the same address as `proxyAddress`: CrowdSec lives in the
            reverse proxy's netns, because that is where the pre-DNAT source
            address of a WAN request is visible.

            Its port must additionally be source-restricted to THIS
            container's address on the far end; adding the target here alone
            produces a job that times out.
          '';
        };

        metricsPort = lib.mkOption {
          type = lib.types.port;
          default = 6060;
          description = "CrowdSec's Prometheus listener (its own upstream default).";
        };

        # No `wanEntryPoint` option: Traefik's per-entrypoint counters do not exist until a
        # request was served. `up{job="traefik"}` is the signal; Traefik exits if it cannot bind.
      };

      # llama-swap's /metrics, reached on the host end of mon0. No address option: the module
      # already knows it.
      localAi = {
        enable = lib.mkEnableOption ''
          scraping llama-server's metrics over mon0

          Requires an `exposeOn` entry on the same machine's @clanarchy/local-ai
          `inference` role whose `address` is this module's monHostAddr
          (fdca:fe90::1) and whose `allowedSource` is this container's end —
          llama-swap binds loopback and a container cannot reach that.

          The bespoke `metricsProxy.{enable,address}` pair this text used to
          name is gone; `exposeOn` is one list for every consumer. And note
          that an entry here is only THREE of the four required parts: the
          fourth is the veth itself, `extraVeths.mon0` on this container, whose
          name is host-global. M29 found that a name collision silently removes
          a container's leg while every indicator on the host still reads
          healthy; machines/ernst/networking.nix asserts uniqueness now
        '';

        # No `model` option: llama-swap's /metrics needs no parameter and is up without a
        # resident model.  curl -s 'http://[fdca:fe90::1]:11434/metrics' | head
      };

      zerotierInstance = lib.mkOption {
        type = lib.types.str;
        default = "zerotier";
        description = ''
          Name of the clan zerotier inventory instance.  It is part of the
          generator name the client addresses are read from
          (`zerotier-ip-<machine>-<instance>`), so a renamed instance silently
          produces an empty target list without it.
        '';
      };

      retentionTime = lib.mkOption {
        type = lib.types.str;
        default = "400d";
        description = ''
          Prometheus TSDB retention.  See the disk-math comment in the module
          for how this number was arrived at — briefly: disk is not the binding
          constraint by four orders of magnitude, so it is chosen from
          usefulness (13 months, so a year-over-year comparison always has last
          year's same month in window) and backstopped by a size cap.
        '';
      };

      retentionSize = lib.mkOption {
        type = lib.types.str;
        default = "64GB";
        description = ''
          Hard cap on TSDB size, ~8x the estimate.  This is not a capacity
          plan; it is the thing that stops a cardinality explosion from filling
          the dataset that also holds every *arr database.
        '';
      };

      scrapeInterval = lib.mkOption {
        type = lib.types.str;
        default = "60s";
        description = ''
          Global scrape interval.  60s and not the 15s Prometheus defaults to:
          three of the four machines are battery-powered, sample volume and
          therefore retention scale linearly with it, and nothing alerted on
          here resolves faster than minutes.
        '';
      };
    };

    perInstance = {
      settings,
      roles,
      machine,
      ...
    }: {
      nixosModule = {
        config,
        lib,
        pkgs,
        ...
      }: let
        # Identity on the Services VLAN.
        vethName = "vb-monitoring";

        # Numeric ids from machines/ernst/allocations.nix: nspawn passes them through unmapped
        # onto zdata. Not in group media.
        prometheusUid = 3006;
        prometheusGid = 3006;
        grafanaUid = 3007;
        grafanaGid = 3007;

        # Targets, generated from clan role membership.
        clientRole = roles.client or {machines = {};};
        clientNames = lib.attrNames clientRole.machines;

        # The server scrapes itself over mon0 and every other client over ZeroTier.
        addrOf = name:
          if name == machine.name
          then monHostAddr
          else ztIpOf settings.zerotierInstance name;

        # Unresolvable machines are dropped and reported in `warnings`.
        resolvable = lib.filter (n: addrOf n != null) clientNames;
        unresolvable = lib.filter (n: addrOf n == null) clientNames;

        settingsOf = name: clientRole.machines.${name}.settings;

        # An IPv6 literal has to be bracketed in a Prometheus target.
        targetFor = name: port: let a = addrOf name; in "[${a}]:${toString port}";

        # One static_config per machine; `instance` is set explicitly so legends are readable.
        staticFor = name: port: {
          targets = [(targetFor name port)];
          labels = {
            instance = name;
            always_on =
              if (settingsOf name).alwaysOn
              then "true"
              else "false";
          };
        };

        # Machines that run a given optional exporter.
        withExporter = which: lib.filter (n: (settingsOf n).exporters.${which}) resolvable;

        # Secrets staging on the host: a directory we own, not a bind of /run/secrets (which is
        # replaced on every deploy). 0711 so each consumer can traverse to its own file.
        secretsDir = "/run/monitoring-secrets";
        ntfyConfFile = "${secretsDir}/ntfy.yml";
        grafanaPwFile = "${secretsDir}/grafana-admin-password";
        grafanaKeyFile = "${secretsDir}/grafana-secret-key";

        # The bare-value file: Prometheus reads the whole file as the password.
        navidromePwFile = "${secretsDir}/navidrome-metrics-password";

        unifiPwFile = "${secretsDir}/unifi-password";
        unifiPwGen =
          if config.clan.core.vars.generators ? unifi-unpoller
          then config.clan.core.vars.generators.unifi-unpoller
          else {files."password".path = "/no-such-path";};

        jellyfinKeyFile = "${secretsDir}/jellyfin-api-key";
        jellyfinKeyGen = let
          g = settings.mediaStack.jellyfinApiKeyGenerator;
        in
          if config.clan.core.vars.generators ? ${g}
          then config.clan.core.vars.generators.${g}
          else {files."api-key".path = "/no-such-path";};

        hassTokenFile = "${secretsDir}/homeassistant-token";
        hassTokenGen = let
          g = settings.mediaStack.homeAssistantTokenGenerator;
        in
          if config.clan.core.vars.generators ? ${g}
          then config.clan.core.vars.generators.${g}
          else {files."token".path = "/no-such-path";};

        # Guarded: naming a generator that does not exist is an evaluation error.
        navidromeMetricsGen =
          if config.clan.core.vars.generators ? navidrome-metrics
          then config.clan.core.vars.generators.navidrome-metrics
          else {files."password".path = "/no-such-path";};

        # Guarded, so the assertion below can name the option that is off.
        ntfyUrlFile =
          if config.clan.core.vars.generators ? zfs-ntfy
          then config.clan.core.vars.generators.zfs-ntfy.files."url".path
          else "/no-such-path";

        grafanaGen = config.clan.core.vars.generators.monitoring-grafana;

        # Guarded on `enable`, like ntfyUrlFile.
        oidc = settings.authelia.oidc;
        grafanaOidcFile = "${secretsDir}/grafana-oidc-client-secret";
        oidcSecretPath =
          if oidc.enable
          then config.clan.core.vars.generators.${oidc.secretGenerator}.files.${oidc.secretFile}.path
          else "/no-such-path";

        # Optional ntfy bearer token, on the same switch as the zedlet's.
        ntfyAuth = config.clanarchy.zfs.ntfy.auth.enable;
        ntfyTokenFile =
          if ntfyAuth
          then config.clan.core.vars.generators.zfs-ntfy-token.files."token".path
          else "/no-such-path";

        # Dashboards as code; folders become Grafana folders. The fleet overview is JSON, the
        # rest is ./monitoring-dashboards.nix.
        serviceDashboards = import ./monitoring-dashboards.nix {inherit lib;};
        dashboardDir = pkgs.runCommand "clanarchy-grafana-dashboards" {} (''
            mkdir -p $out/Fleet
            cp ${./monitoring-dashboard.json} $out/Fleet/clanarchy-fleet.json
          ''
          + lib.optionalString (settings.unifi.url != "") ''
            mkdir -p $out/Network
            cp ${./monitoring-unifi}/*.json $out/Network/
          ''
          + lib.concatStrings (lib.mapAttrsToList (path: dash: ''
              mkdir -p "$out/${dirOf path}"
              cp ${pkgs.writeText "${baseNameOf path}.json" (builtins.toJSON dash)} "$out/${path}.json"
            '')
            serviceDashboards));
      in
        lib.mkMerge [
          # Prompted: the account is created in UniFi OS by hand. Only declared when a controller
          # is set.
          (lib.mkIf (settings.unifi.url != "") {
            clan.core.vars.generators.unifi-unpoller = {
              files."password".secret = true;
              prompts."password" = {
                description = "Password of the view-only UniFi account '${settings.unifi.user}' for unpoller (UniFi OS → Admins & Users)";
                type = "hidden";
              };
              runtimeInputs = [pkgs.coreutils];
              script = ''
                printf '%s' "$(cat "$prompts/password")" > "$out/password"
              '';
            };
          })
          {
            # Holding this role without the ntfy var would bake "/no-such-path" into the staging
            # unit; fail at evaluation instead.
            assertions = [
              {
                assertion = config.clanarchy.zfs.ntfy.enable;
                message = ''
                  @clanarchy/monitoring's server role reuses the ntfy topic from
                  modules/observability/zfs-ntfy.nix — one alerting path, not two.
                  Set `clanarchy.zfs.ntfy.enable = true` on this machine and run
                  `clan vars generate <machine>`.
                '';
              }
              {
                # A target without its credential reads as an outage (401); fail the build instead.
                assertion =
                  settings.mediaStack.navidromeAddress
                  == ""
                  || settings.mediaStack.navidromeMetricsPasswordFile != null;
                message = ''
                  @clanarchy/monitoring: mediaStack.navidromeAddress is set but
                  mediaStack.navidromeMetricsPasswordFile is null.  Navidrome's
                  /metrics demands HTTP Basic, so the scrape would 401 and the
                  job would report up=0 — which reads as the service being down
                  rather than as a missing credential.
                  Point it at the staged bare-value file (see the option's
                  description, and the navidrome-metrics generator in
                  machines/ernst/containers/arr/).
                '';
              }
              {
                assertion =
                  settings.mediaStack.homeAssistantAddress
                  == ""
                  || config.clan.core.vars.generators ? ${settings.mediaStack.homeAssistantTokenGenerator};
                message = ''
                  @clanarchy/monitoring: mediaStack.homeAssistantAddress is set
                  but no `${settings.mediaStack.homeAssistantTokenGenerator}`
                  generator exists on this machine.  Set `metrics.enable` on the
                  @clanarchy/haos instance (which declares it), or clear the
                  address.
                '';
              }
            ];

            warnings = lib.optional (unresolvable != []) ''
              @clanarchy/monitoring: no ZeroTier address on record for
              ${lib.concatStringsSep ", " unresolvable} — they hold roles.client
              but are NOT being scraped.  Run `clan vars generate <machine>` for
              each, commit vars/shared/, and re-deploy this machine.
            '';

            # Run `clan vars generate` before deploying, or "/no-such-path" is baked in.
            systemd.services.monitoring-secrets = {
              description = "Stage the ntfy topic and Grafana admin password for container@monitoring";
              after = ["local-fs.target"];
              before = ["container@monitoring.service"];
              requiredBy = ["container@monitoring.service"];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
              };
              script = ''
                set -euo pipefail

                install -d -m 0711 -o root -g root ${secretsDir}

                # ── ntfy ────────────────────────────────────────────────────
                #
                # zfs-ntfy stores ONE value, and it is EITHER a full topic URL
                # OR a bare topic — the prompt asks for a URL and in the same
                # sentence suggests `openssl rand -hex 12`, which is a topic.
                # ernst's is a bare topic.
                #
                # alertmanager-ntfy needs the two halves separately (baseurl for
                # the instance, topic for the channel), so they are split with
                # THE ZEDLET'S OWN SPLITTER — not a second copy of the logic
                # here.  Two publishers that disagree about how to read one
                # value is exactly how "one alerting path" quietly becomes two,
                # and this milestone's ZED/Prometheus split is built on them
                # landing on the same topic.
                #
                # A second clan var was the obvious alternative and is worse: it
                # would be a second thing to keep in step, with nothing checking
                # that it agrees.
                #
                # This FAILS THE UNIT on a value it cannot read, which stops the
                # container — deliberate.  alertmanager-ntfy with an empty topic
                # starts fine and posts into the void, and a monitoring stack
                # that silently cannot notify is worse than one that is
                # obviously down.  It is also how the bare-topic shape was found
                # at all: the zedlet had been failing on it in silence.
                if ! split=$(${config.clanarchy.zfs.ntfy.splitScript} ${ntfyUrlFile}); then
                  echo "cannot read a base URL and topic out of the zfs-ntfy var" >&2
                  exit 1
                fi
                base=''${split%% *}
                topic=''${split##* }

                # Built line by line rather than with a heredoc, because the
                # optional token has to come out of a FILE and never out of a
                # shell variable: this unit runs as root and its environment is
                # inherited by everything it forks.  `tr` writes the value
                # straight into the redirect.
                umask 077
                {
                  echo "ntfy:"
                  echo "  baseurl: $base"
                  ${lib.optionalString ntfyAuth ''
                  echo "  auth:"
                  printf '    token: '
                  tr -d '[:space:]' < ${ntfyTokenFile}
                  echo
                ''}
                  echo "  notification:"
                  echo "    topic: $topic"
                } > ${ntfyConfFile}.new
                chown root:root ${ntfyConfFile}.new
                chmod 0400 ${ntfyConfFile}.new
                mv -f ${ntfyConfFile}.new ${ntfyConfFile}

                # ── Grafana admin password ──────────────────────────────────
                #
                # Owned by the GRAFANA uid, unlike everything else here: grafana
                # reads it itself, unprivileged, through the $__file{} provider
                # in its own config.  0400 with the right owner, inside a 0711
                # directory — see the secretsDir comment.
                install -m 0400 -o ${toString grafanaUid} -g ${toString grafanaGid} \
                  ${grafanaGen.files."admin-password".path} ${grafanaPwFile}

                # ── Navidrome's metrics password, for Prometheus basic_auth ──
                #
                # Owned by the PROMETHEUS uid: prometheus opens it itself,
                # unprivileged, through `basic_auth.password_file`.  Same shape
                # as the grafana pair above and for the same reason.
                #
                # Staged unconditionally but tolerantly — an absent generator
                # leaves an EMPTY file rather than failing this unit.  This unit
                # is `requiredBy` container@monitoring, so failing here takes
                # the whole monitoring stack down; losing every dashboard and
                # every alert because ONE scrape credential is missing is a
                # wildly disproportionate failure.  With an empty file the
                # navidrome job 401s and everything else keeps working, and the
                # `up == 0` on that job is the signal.
                if [ -r ${navidromeMetricsGen.files."password".path} ]; then
                  install -m 0400 -o ${toString prometheusUid} -g ${toString prometheusGid} \
                    ${navidromeMetricsGen.files."password".path} ${navidromePwFile}
                else
                  echo "monitoring-secrets: no Navidrome metrics password at ${navidromeMetricsGen.files."password".path} — run 'clan vars generate ernst'. Staging an empty file; the navidrome scrape will 401 until it exists." >&2
                  install -m 0400 -o ${toString prometheusUid} -g ${toString prometheusGid} \
                    /dev/null ${navidromePwFile}
                fi

                # The UniFi password — only when the job exists.
                ${lib.optionalString (settings.unifi.url != "") ''
                  if [ -r ${unifiPwGen.files."password".path} ]; then
                    install -m 0400 -o ${toString prometheusUid} -g ${toString prometheusGid} \
                      ${unifiPwGen.files."password".path} ${unifiPwFile}
                  else
                    echo "monitoring-secrets: no UniFi password at ${unifiPwGen.files."password".path} — run 'clan vars generate'. Staging an empty file; the unifi job will fail to log in." >&2
                    install -m 0400 -o ${toString prometheusUid} -g ${toString prometheusGid} \
                      /dev/null ${unifiPwFile}
                  fi
                ''}

                # Jellyfin's API key — only when the job exists.
                ${lib.optionalString (settings.mediaStack.jellyfinAddress != "") ''
                  if [ -r ${jellyfinKeyGen.files."api-key".path} ]; then
                    install -m 0400 -o ${toString prometheusUid} -g ${toString prometheusGid} \
                      ${jellyfinKeyGen.files."api-key".path} ${jellyfinKeyFile}
                  else
                    echo "monitoring-secrets: no Jellyfin API key at ${jellyfinKeyGen.files."api-key".path} — run 'clan vars generate'. Staging an empty file; jellyfin_up will be 0." >&2
                    install -m 0400 -o ${toString prometheusUid} -g ${toString prometheusGid} \
                      /dev/null ${jellyfinKeyFile}
                  fi
                ''}

                # Home Assistant's bearer token — only when the job exists,
                # so a fleet without HAOS stages nothing and logs nothing.
                ${lib.optionalString (settings.mediaStack.homeAssistantAddress != "") ''
                  if [ -r ${hassTokenGen.files."token".path} ]; then
                    install -m 0400 -o ${toString prometheusUid} -g ${toString prometheusGid} \
                      ${hassTokenGen.files."token".path} ${hassTokenFile}
                  else
                    echo "monitoring-secrets: no Home Assistant token at ${hassTokenGen.files."token".path} — run 'clan vars generate'. Staging an empty file; the homeassistant scrape will 401." >&2
                    install -m 0400 -o ${toString prometheusUid} -g ${toString prometheusGid} \
                      /dev/null ${hassTokenFile}
                  fi
                ''}

                # ── Grafana secret_key ──────────────────────────────────────
                #
                # Same ownership, and it matters more than the password does:
                # this key encrypts the datasource credentials and any API
                # tokens in grafana.db.  Change it and every stored secret
                # becomes undecryptable — which is why it is generated ONCE and
                # never rotated by a deploy.  See the generator.
                install -m 0400 -o ${toString grafanaUid} -g ${toString grafanaGid} \
                  ${grafanaGen.files."secret-key".path} ${grafanaKeyFile}

                ${lib.optionalString oidc.enable ''
                  # ── M7: the OIDC client secret ──────────────────────────────
                  #
                  # Same ownership as the two above — Grafana reads it itself
                  # through $__file{}, unprivileged.  Its counterpart, the hashed
                  # form the issuer stores, is staged on the other side of this
                  # machine by machines/ernst/containers/authelia.nix out of the
                  # SAME generator run.
                  install -m 0400 -o ${toString grafanaUid} -g ${toString grafanaGid} \
                    ${oidcSecretPath} ${grafanaOidcFile}
                ''}
              '';
            };

            # Leg 2's host half: forward and SNAT the container's one /128 onto ZeroTier (zt+ is a
            # wildcard; the interface is named after the network id).
            # IPv6 forwarding stops the kernel accepting RAs: do not copy this to a machine that gets
            # its IPv6 from RA.
            networking.nat = {
              enable = true;
              enableIPv6 = true;
              externalInterface = "zt+";
              internalIPv6s = ["${monContainerAddr}/128"];
            };

            # Keep NetworkManager off mon0: it does not match nixpkgs' `v[eb]-*` unmanaged rule, and
            # NM would start DHCP on it and can strip its address.
            networking.networkmanager.unmanaged = ["interface-name:${monVeth}"];

            # Grafana's admin password is prompted: it is the break-glass login.
            # A rotated ntfy secret must restart both the staging unit and the container.
            # Guard the definition, not the value: `restartUnits = mkIf …` still materialises the
            # generator, and `clan vars check` then reports its secret missing.
            clan.core.vars.generators.zfs-ntfy.files."url".restartUnits = [
              "monitoring-secrets.service"
              "container@monitoring.service"
            ];

            # Grafana's secret_key: generated once and never rotated; changing it makes stored
            # datasource credentials undecryptable.
            clan.core.vars.generators.monitoring-grafana = {
              files."admin-password".secret = true;
              files."secret-key".secret = true;

              prompts."admin-password" = {
                description = "Grafana admin password (user: admin) at grafana.${settings.domain}";
                type = "hidden";
              };

              runtimeInputs = [pkgs.coreutils];

              script = ''
                set -euo pipefail

                pw=$(tr -d '\n' < "$prompts/admin-password")
                if [ "''${#pw}" -lt 12 ]; then
                  echo "  ✗ too short — Grafana's admin account is reachable from every management VLAN" >&2
                  exit 1
                fi
                printf '%s' "$pw" > "$out/admin-password"

                # base64 of 32 random bytes, newline stripped: Grafana reads the
                # file verbatim and a trailing newline becomes part of the key.
                head -c 32 /dev/urandom | base64 | tr -d '\n' > "$out/secret-key"
              '';
            };

            # The container. `monitoring-secrets` stays hand-written: five files with per-service
            # ownership.
            clanarchy.containers.monitoring = {
              enable = true;
              mac = settings.mac;

              # No uid/gid pin here; the in-container block uses mkForce.

              # An ordered unit, not tmpfiles: a tmpfiles rule for a bound path races the container
              # start. Numeric ids: the host has no passwd entry for them.
              stateDirs = [
                {
                  path = settings.stateDir;
                  owner = "root";
                  group = "root";
                  mode = "0755";
                }
                {
                  path = "${settings.stateDir}/prometheus";
                  owner = prometheusUid;
                  group = prometheusGid;
                }
                {
                  path = "${settings.stateDir}/grafana";
                  owner = grafanaUid;
                  group = grafanaGid;
                }
              ];

              # Leg 2: one route per clan machine via the host end.
              ula = [
                {
                  veth = monVeth;
                  hostAddress6 = monHostAddr;
                  localAddress6 = monContainerAddr;
                  routes = map (name: {
                    Destination = "${addrOf name}/128";
                    Gateway = monHostAddr;
                  }) (lib.filter (n: n != machine.name) resolvable);
                }
              ];

              bindMounts = {
                "/var/lib/prometheus2" = {
                  hostPath = "${settings.stateDir}/prometheus";
                  isReadOnly = false;
                };
                "/var/lib/grafana" = {
                  hostPath = "${settings.stateDir}/grafana";
                  isReadOnly = false;
                };
                "${secretsDir}" = {
                  hostPath = secretsDir;
                  isReadOnly = true;
                };
              };

              # Only Grafana's port is open. The second source is the break-glass path over the ULA
              # leg, which does not pass through Authelia.
              allowFrom = [
                {
                  peer = settings.proxyAddress;
                  port = ports.grafana;
                }
                {
                  peer = monHostAddr;
                  port = ports.grafana;
                }
              ];

              config = {
                config,
                pkgs,
                lib,
                ...
              }: {
                time.timeZone = "Europe/Berlin";

                # Both upstream modules set uid and gid from config.ids, so mkForce is needed.
                # isSystemUser must be restated once the uid is pinned above 1000.
                users.users.prometheus = {
                  isSystemUser = true;
                  uid = lib.mkForce prometheusUid;
                };
                users.groups.prometheus.gid = lib.mkForce prometheusGid;

                users.users.grafana = {
                  isSystemUser = true;
                  uid = lib.mkForce grafanaUid;
                };
                users.groups.grafana.gid = lib.mkForce grafanaGid;

                # Jellyfin's API as metrics (monitoring-jellyfin-exporter.py); this container reaches
                # Jellyfin, the host does not. The key file is read per scrape.
                # UniFi (unpoller): the UDM's certificate is self-signed; DPI is off.
                services.prometheus.exporters.unpoller = lib.mkIf (settings.unifi.url != "") {
                  enable = true;
                  listenAddress = "127.0.0.1";
                  port = ports.unpoller;
                  user = "prometheus";
                  group = "prometheus";
                  controllers = [
                    {
                      inherit (settings.unifi) url user;
                      pass = unifiPwFile;
                      verify_ssl = false;
                      save_sites = true;
                      save_dpi = false;
                      hash_pii = false;
                    }
                  ];
                };

                systemd.services.clanarchy-jellyfin-exporter = lib.mkIf (settings.mediaStack.jellyfinAddress != "") {
                  description = "Jellyfin API metrics (now playing, library)";
                  wantedBy = ["multi-user.target"];
                  after = ["network-online.target"];
                  wants = ["network-online.target"];
                  serviceConfig = {
                    ExecStart = "${pkgs.python3}/bin/python3 -I ${./monitoring-jellyfin-exporter.py} 127.0.0.1 ${toString ports.jellyfinApi} http://${settings.mediaStack.jellyfinAddress}:${toString settings.mediaStack.jellyfinPort} ${jellyfinKeyFile}";
                    User = "prometheus";
                    Group = "prometheus";
                    Restart = "always";
                    RestartSec = 10;
                    DynamicUser = false;
                    ProtectSystem = "strict";
                    ProtectHome = true;
                    PrivateTmp = true;
                    NoNewPrivileges = true;
                  };
                };

                # Retention 400 days so a year-over-year comparison is always in the window (about 8 GB).
                # The 64 GB size cap is a guard against a cardinality explosion.
                # Check: nixos-container run monitoring -- curl -s \
                #   'localhost:9090/api/v1/query?query=prometheus_tsdb_head_series'
                services.prometheus = {
                  enable = true;
                  listenAddress = "127.0.0.1";
                  port = ports.prometheus;
                  retentionTime = settings.retentionTime;
                  extraFlags = ["--storage.tsdb.retention.size=${settings.retentionSize}"];

                  # Syntax-only: the full check stats credential files that are staged at runtime and
                  # fails the build.
                  checkConfig = "syntax-only";

                  globalConfig = {
                    scrape_interval = settings.scrapeInterval;
                    evaluation_interval = settings.scrapeInterval;
                    external_labels.clan = "clanarchy";
                  };

                  # Scrape targets are generated from `roles.client.machines`; nothing is listed by hand.
                  scrapeConfigs =
                    [
                      {
                        job_name = "node";
                        static_configs = map (n: staticFor n ports.node) resolvable;
                      }
                      {
                        job_name = "zfs";
                        static_configs = map (n: staticFor n ports.zfs) (withExporter "zfs");
                      }
                      {
                        job_name = "smartctl";
                        static_configs = map (n: staticFor n ports.smartctl) (withExporter "smartctl");
                      }
                      # Traefik's metrics entryPoint: the only source of certificate expiry data.
                      {
                        job_name = "traefik";
                        static_configs = [
                          {
                            targets = ["${settings.proxyAddress}:${toString ports.traefik}"];
                            labels.instance = "traefik";
                          }
                        ];
                      }
                      # Authelia's telemetry listener; no alert, dashboard and history only.
                    ]
                    ++ lib.optional (settings.authelia.address != "") {
                      job_name = "authelia";
                      static_configs = [
                        {
                          targets = ["${settings.authelia.address}:${toString settings.authelia.metricsPort}"];
                          labels.instance = "authelia";
                        }
                      ];
                    }
                    # CrowdSec carries an alert (ExposedAndUnprotected): its failure is silent.
                    ++ lib.optional (settings.crowdsec.address != "") {
                      job_name = "crowdsec";
                      static_configs = [
                        {
                          targets = ["${settings.crowdsec.address}:${toString settings.crowdsec.metricsPort}"];
                          labels.instance = "crowdsec";
                        }
                      ];
                    }
                    # Media-stack targets, each conditional on its own address.
                    ++ lib.optional (settings.mediaStack.arrAddress != "") {
                      job_name = "scraparr";
                      static_configs = [
                        {
                          targets = ["${settings.mediaStack.arrAddress}:${toString settings.mediaStack.scraparrPort}"];
                          labels.instance = "scraparr";
                        }
                      ];
                    }
                    ++ lib.optional (settings.mediaStack.jellyfinAddress != "") {
                      job_name = "jellyfin";
                      static_configs = [
                        {
                          targets = ["${settings.mediaStack.jellyfinAddress}:${toString settings.mediaStack.jellyfinPort}"];
                          labels.instance = "jellyfin";
                        }
                      ];
                    }
                    ++ lib.optional (settings.unifi.url != "") {
                      job_name = "unifi";
                      static_configs = [
                        {
                          targets = ["127.0.0.1:${toString ports.unpoller}"];
                          labels.instance = "udm";
                        }
                      ];
                    }
                    ++ lib.optional (settings.mediaStack.jellyfinAddress != "") {
                      job_name = "jellyfin-api";
                      static_configs = [
                        {
                          targets = ["127.0.0.1:${toString ports.jellyfinApi}"];
                          labels.instance = "jellyfin";
                        }
                      ];
                    }
                    # Immich.
                    ++ lib.optional (settings.mediaStack.immichAddress != "") {
                      job_name = "immich";
                      static_configs = [
                        {
                          targets = ["${settings.mediaStack.immichAddress}:${toString settings.mediaStack.immichMetricsPort}"];
                          labels.instance = "immich";
                        }
                      ];
                    }
                    # Miniflux. Karakeep has no metrics endpoint; its failed units are seen by the
                    # container-units collector.
                    ++ lib.optional (settings.mediaStack.minifluxAddress != "") {
                      job_name = "miniflux";
                      static_configs = [
                        {
                          targets = ["${settings.mediaStack.minifluxAddress}:${toString settings.mediaStack.minifluxPort}"];
                          labels.instance = "miniflux";
                        }
                      ];
                    }
                    # Mail: watch the queue-age and queue-size series, not only `up`.
                    ++ lib.optional (settings.mediaStack.mailAddress != "") {
                      job_name = "mail";
                      static_configs = [
                        {
                          targets = ["${settings.mediaStack.mailAddress}:${toString settings.mediaStack.mailPort}"];
                          labels.instance = "mail";
                        }
                      ];
                    }
                    # Navidrome, the only authenticated scrape. The username is fixed to `navidrome`.
                    ++ lib.optional (settings.mediaStack.navidromeAddress != "") {
                      job_name = "navidrome";
                      basic_auth = {
                        username = "navidrome";
                        password_file = settings.mediaStack.navidromeMetricsPasswordFile;
                      };
                      static_configs = [
                        {
                          targets = ["${settings.mediaStack.navidromeAddress}:${toString settings.mediaStack.navidromePort}"];
                          labels.instance = "navidrome";
                        }
                      ];
                    }
                    ++ lib.optional (settings.mediaStack.homeAssistantAddress != "") {
                      job_name = "homeassistant";
                      metrics_path = "/api/prometheus";
                      authorization.credentials_file = hassTokenFile;
                      static_configs = [
                        {
                          targets = ["${settings.mediaStack.homeAssistantAddress}:${toString settings.mediaStack.homeAssistantPort}"];
                          labels.instance = "homeassistant";
                        }
                      ];
                    }
                    ++ lib.optional (settings.mediaStack.qbittorrentAddress != "") {
                      job_name = "qbittorrent";
                      static_configs = [
                        {
                          targets = ["${settings.mediaStack.qbittorrentAddress}:${toString settings.mediaStack.qbittorrentExporterPort}"];
                          labels.instance = "qbittorrent";
                        }
                      ];
                    }
                    # llama-swap's /metrics (not llama-server's), reached over mon0 on the host end.
                    ++ lib.optional settings.localAi.enable {
                      job_name = "llama";
                      static_configs = [
                        {
                          targets = ["[${monHostAddr}]:${toString ports.llama}"];
                          labels.instance = "llama-swap";
                        }
                      ];
                    }
                    ++ [
                      # The stack watching itself, on loopback.
                      {
                        job_name = "prometheus";
                        static_configs = [
                          {
                            targets = ["127.0.0.1:${toString ports.prometheus}"];
                            labels.instance = "prometheus";
                          }
                        ];
                      }
                      {
                        job_name = "alertmanager";
                        static_configs = [
                          {
                            targets = ["127.0.0.1:${toString ports.alertmanager}"];
                            labels.instance = "alertmanager";
                          }
                        ];
                      }
                      {
                        job_name = "grafana";
                        static_configs = [
                          {
                            targets = ["127.0.0.1:${toString ports.grafana}"];
                            labels.instance = "grafana";
                          }
                        ];
                      }
                    ];

                  alertmanagers = [
                    {static_configs = [{targets = ["127.0.0.1:${toString ports.alertmanager}"];}];}
                  ];

                  # Rules, written as JSON. No rule on zfs_pool_health: ZED owns pool state.
                  rules = [
                    (builtins.toJSON {
                      groups = [
                        {
                          name = "clanarchy";
                          rules =
                            [
                            ]
                            ++ lib.optional (settings.crowdsec.address != "") (
                              # ExposedAndUnprotected: CrowdSec down, or the bouncer no longer pulling decisions
                              # (agent healthy, nothing dropped). The bouncer is invisible to node_exporter.
                              # `or vector(0)` makes a never-registered bouncer fire too.
                              {
                                alert = "ExposedAndUnprotected";
                                expr = ''
                                  (
                                    (up{job="crowdsec"} == 0)
                                    or
                                    (
                                      (sum(rate(cs_lapi_bouncer_requests_total{route="/v1/decisions/stream"}[10m])) or vector(0))
                                      == 0
                                    )
                                  )
                                  and on() (up{job="traefik"} == 1)
                                '';
                                "for" = "15m";
                                labels.severity = "critical";
                                annotations = {
                                  summary = "WAN ingress is up and CrowdSec is not protecting it";
                                  description = "Traefik is serving — which means the `wan` entryPoint is bound and reachable from the internet — while either the CrowdSec agent is not answering scrapes or the firewall bouncer has stopped pulling decisions. Bans are not being enforced. Check `nixos-container run traefik -- systemctl status crowdsec crowdsec-firewall-bouncer`.";
                                };
                              }
                            )
                            ++ [
                              # A global IPv6 address on ernst means the line changed (the fleet is IPv4-only).
                              # ernst only: laptops roam and get GUAs legitimately. `absent()` covers a dead collector.
                              {
                                alert = "UnexpectedIPv6GlobalAddress";
                                expr = ''
                                  (clanarchy_ipv6_global_addresses > 0)
                                  or
                                  (absent(clanarchy_ipv6_global_addresses) == 1)
                                '';
                                "for" = "15m";
                                labels.severity = "critical";
                                annotations = {
                                  summary = "IPv6 global address on {{ $labels.instance }} — SN2 assumed none exist";
                                  description = "An IPv6 global-scope address (non-ULA) appeared, or the collector stopped reporting. SN2's IPv4-only decision rests on there being none. On ernst this is urgent: Traefik's entryPoints are wildcard listens, so a global address makes every router reachable on a path that bypasses the UDM-Pro DNAT and therefore the `wan` entryPoint, and the firewall bouncer has no ip6 table so those routers would also be unbannable. Check `ip -6 addr show scope global` and `journalctl -u clanarchy-ipv6-guard`.";
                                };
                              }

                              # Mail deliverability: three rules, one per remedy (PTR, delisting, broken check).
                              {
                                alert = "MailReverseDnsBroken";
                                expr = ''
                                  (clanarchy_mail_fcrdns_ok == 0)
                                  or
                                  (absent(clanarchy_mail_fcrdns_ok) == 1)
                                '';
                                "for" = "6h";
                                labels.severity = "critical";
                                annotations = {
                                  summary = "Mail reverse DNS no longer forward-confirmed";
                                  description = "The PTR for the public address and its forward A record no longer agree, or the collector stopped reporting. This is the single fact M31's outbound mail rests on: Vodafone set the PTR to mail.goclan.org on request, and if a tariff change or renumbering takes it away, Outlook rejects outright and Gmail/GMX junk — silently, with nothing wrong on this host. Check `dig -x` and `dig A` by hand (docs/guides/mail.md, Phase 0), then either get the PTR restored or enable the smarthost escape hatch. 6h because DNS propagation and a brief resolver wobble are not worth paging for.";
                                };
                              }

                              {
                                alert = "MailIpBlocklisted";
                                expr = ''clanarchy_mail_dnsbl_listed == 1'';
                                "for" = "6h";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "Mail IP listed on {{ $labels.list }}";
                                  description = "The public address is listed on {{ $labels.list }}. It was delisted from Barracuda by hand on 2026-10-06; a residential address can be re-listed because of something a neighbour's infected machine does, and the symptom is mail quietly not arriving. Most lists have a free self-service removal form — docs/guides/mail.md, Phase 0, carries the links. Warning and not critical: one list is a degradation, and the FCrDNS alert covers the case where delivery stops outright.";
                                };
                              }

                              {
                                alert = "MailDnsblCheckUnusable";
                                expr = ''clanarchy_mail_dnsbl_usable == 0'';
                                "for" = "24h";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "Blocklist check for {{ $labels.list }} is not answering its own test points";
                                  description = "{{ $labels.list }} failed the positive control — 127.0.0.2 should answer listed and 127.0.0.1 clean — so its verdict for our address is not trustworthy and no `listed` series is being emitted for it. The usual cause is the query being refused rather than the list being down: Spamhaus answers 127.255.255.254 to anything arriving via a large public resolver, which is why these queries go through the mail container's kresd. Check that container@mail is up and that `nixos-container run mail -- dig +short 2.0.0.127.zen.spamhaus.org` returns 127.0.0.x. SN3: this alert exists so a refused query cannot masquerade as a clean one.";
                                };
                              }

                              # Host down: always_on machines only. 10m so a reboot or deploy does not page.
                              {
                                alert = "InstanceDown";
                                expr = ''up{always_on="true"} == 0'';
                                "for" = "10m";
                                labels.severity = "critical";
                                annotations = {
                                  summary = "{{ $labels.instance }} is not answering scrapes";
                                  description = "job {{ $labels.job }} on {{ $labels.instance }} has been down for 10 minutes.";
                                };
                              }

                              # SMART status 0 is the drive's own verdict: replace it.
                              {
                                alert = "SmartFailurePredicted";
                                expr = "smartctl_device_smart_status == 0";
                                "for" = "15m";
                                labels.severity = "critical";
                                annotations = {
                                  summary = "SMART self-assessment FAILED on {{ $labels.instance }}";
                                  description = "device {{ $labels.device }} ({{ $labels.model_name }}) reports its own health check as failing. Replace it.";
                                };
                              }

                              # Filesystem filling up. The exclusion list keeps /nix/store, tmpfs and the impermanence
                              # overlays out. 1h: an import can cross the threshold briefly.
                              {
                                alert = "FilesystemFillingUp";
                                expr = ''
                                  100 - (
                                    node_filesystem_avail_bytes{fstype!~"tmpfs|ramfs|overlay|squashfs|autofs|nsfs|devtmpfs|efivarfs"}
                                    / node_filesystem_size_bytes{fstype!~"tmpfs|ramfs|overlay|squashfs|autofs|nsfs|devtmpfs|efivarfs"}
                                    * 100
                                  ) > 85
                                '';
                                "for" = "1h";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "{{ $labels.mountpoint }} on {{ $labels.instance }} is over 85% full";
                                  description = "{{ $labels.mountpoint }} ({{ $labels.fstype }}) has been above 85% for an hour.";
                                };
                              }

                              # Any failed systemd unit (where the systemd collector is on: ernst).
                              # Podman's transient healthcheck units are excluded; PodmanContainerUnhealthy names them.
                              {
                                alert = "SystemdUnitFailed";
                                expr = ''node_systemd_unit_state{state="failed",name!~"[0-9a-f]{64}-[0-9a-f]+\\.(service|timer)"} == 1'';
                                "for" = "15m";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "{{ $labels.name }} has failed on {{ $labels.instance }}";
                                  description = "systemd unit {{ $labels.name }} has been in the failed state for 15 minutes.";
                                };
                              }

                              # Any failed unit inside an nspawn container; the host's collector cannot see those.
                              {
                                alert = "ContainerSystemdUnitFailed";
                                expr = ''clanarchy_container_systemd_unit_failed == 1'';
                                "for" = "15m";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "{{ $labels.name }} has failed in container {{ $labels.container }} on {{ $labels.instance }}";
                                  description = "systemd unit {{ $labels.name }} inside nspawn container {{ $labels.container }} has been in the failed state for 15 minutes. Inspect with: systemctl -M {{ $labels.container }} status {{ $labels.name }}";
                                };
                              }

                              # Podman container unhealthy. 10m: a container with on-failure=kill restarts first.
                              {
                                alert = "PodmanContainerUnhealthy";
                                expr = ''clanarchy_podman_container_unhealthy == 1'';
                                "for" = "10m";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "Container {{ $labels.container }} is unhealthy on {{ $labels.instance }}";
                                  description = "podman container {{ $labels.container }} has failed its healthcheck for 10 minutes. Inspect with: podman healthcheck run {{ $labels.container }}; journalctl -u podman-{{ $labels.container }}";
                                };
                              }

                              # A crash-looping process is not a failed unit. Threshold 3 per hour (Kodi crashed 4
                              # times in six minutes and nothing else would have reported it).
                              {
                                alert = "ProcessCrashLooping";
                                expr = ''clanarchy_coredumps_recent >= 3'';
                                "for" = "5m";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "{{ $labels.exe }} has dumped core {{ $value }} times in an hour on {{ $labels.instance }}";
                                  description = "{{ $labels.exe }} is crash-looping with {{ $labels.signal }}. Inspect with: coredumpctl list {{ $labels.exe }}";
                                };
                              }

                              # FRITZ!Box SAT>IP leg dead: Live TV is down. The link can read UP while the NIC is
                              # detached (2026-12-19), so this probes the path, not the link. `absent()` covers a dead
                              # collector; scoped to the machine that runs it. 15m rides out a FRITZ!Box reboot.
                              {
                                alert = "FritzSatipUnreachable";
                                expr = ''
                                  (clanarchy_fritz_satip_up == 0)
                                  or
                                  (absent(clanarchy_fritz_satip_up{instance="ernst"}) == 1)
                                '';
                                "for" = "15m";
                                labels.severity = "critical";
                                annotations = {
                                  summary = "Tvheadend cannot reach the FRITZ!Box tuners — Live TV is down";
                                  description = "The SAT>IP description at 192.168.178.1:49000 has not answered from the tvheadend container for 15 minutes (or the probe stopped reporting). Kodi shows this as \"No free adapter available\". First check `journalctl -k -g fritzlan0`: if it says `PCIe link lost, device now detached`, the onboard I226-V fell off the bus, and as root on ernst `echo 1 > /sys/bus/pci/devices/0000:0b:00.0/remove; echo 1 > /sys/bus/pci/rescan` brings it back without a reboot, then `systemctl -M tvheadend restart tvheadend`. Otherwise check the cable is in a normal FRITZ LAN port (not the guest port) and that the box is powered. Probe log: journalctl -u clanarchy-fritz-satip.";
                                };
                              }

                              # HBA hot: 95 °C leaves room before the card faults (it did at 106-112 °C).
                              {
                                alert = "HbaTemperatureHigh";
                                expr = ''clanarchy_hba_temperature_celsius > 95'';
                                "for" = "5m";
                                labels.severity = "critical";
                                annotations = {
                                  summary = "SAS HBA {{ $labels.controller }} at {{ $value }} °C on {{ $labels.instance }}";
                                  description = "The HBA behind the data pool is overheating. Check the airflow over the card (case fan, dust, cabling). At ~105 °C it starts resetting itself.";
                                };
                              }

                              # Any IOC reset stalls every disk behind the card.
                              {
                                alert = "HbaResetting";
                                expr = ''increase(clanarchy_hba_ioc_resets_total[30m]) > 0'';
                                labels.severity = "critical";
                                annotations = {
                                  summary = "SAS HBA {{ $labels.host }} ({{ $labels.board }}) is resetting on {{ $labels.instance }}";
                                  description = "The mpt3sas controller has done IOC resets in the last 30 minutes. Check its temperature and: journalctl -k -g mpt3sas";
                                };
                              }

                              # HBA collector broken or its file stale.
                              {
                                alert = "HbaCollectorFailing";
                                expr = ''
                                  clanarchy_hba_collector_success == 0
                                  or (time() - node_textfile_mtime_seconds{file=~".*/hba\\.prom"}) > 600
                                '';
                                "for" = "15m";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "HBA temperature collector is not reporting on {{ $labels.instance }}";
                                  description = "storcli returned no temperature, or hba.prom has not been rewritten for 10 minutes, so HbaTemperatureHigh is blind. Check journalctl -u clanarchy-hba.";
                                };
                              }

                              # Container collector broken: it must not answer "nothing failed" when it cannot ask.
                              {
                                alert = "ContainerUnitCollectorFailing";
                                expr = ''clanarchy_container_units_collector_success == 0'';
                                "for" = "15m";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "Container unit collector could not query every container on {{ $labels.instance }}";
                                  description = "At least one nspawn container did not answer systemctl -M for 15 minutes, so ContainerSystemdUnitFailed is blind to it. Check `machinectl list` and journalctl -u clanarchy-container-units.";
                                };
                              }

                              # ZED not running: a stopped unit does not trip SystemdUnitFailed.
                              {
                                alert = "ZedNotRunning";
                                expr = ''node_systemd_unit_state{name="zfs-zed.service",state="active"} == 0'';
                                "for" = "15m";
                                labels.severity = "critical";
                                annotations = {
                                  summary = "ZFS event daemon is not running on {{ $labels.instance }}";
                                  description = "zfs-zed is the ONLY path that alerts on a pool going degraded (modules/observability/zfs-ntfy.nix). While it is down, pool state changes are unmonitored.";
                                };
                              }

                              # Certificate expiring: at 14 days two renewals have already failed.
                              {
                                alert = "CertificateExpiringSoon";
                                expr = "(traefik_tls_certs_not_after - time()) / 86400 < 14";
                                "for" = "1h";
                                labels.severity = "critical";
                                annotations = {
                                  summary = "TLS certificate expires in under 14 days";
                                  description = "{{ $labels.cn }}{{ $labels.sans }} has {{ $value | printf \"%.0f\" }} days left. Renewal has already failed at least twice — check `journalctl -u traefik` in the traefik container.";
                                };
                              }
                            ]
                            ++ lib.optional (settings.mediaStack.minifluxAddress != "") (
                              # A Miniflux feed broken for 12h is gone, not a DNS wobble.
                              {
                                alert = "MinifluxFeedBroken";
                                expr = "max(miniflux_broken_feeds) > 0";
                                "for" = "12h";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "{{ $value }} Miniflux feed(s) failing for 12h";
                                  description = "Miniflux has failed to fetch at least one feed on every poll for 12 hours, so nothing from it reaches Karakeep. Miniflux → Feeds shows the error per feed: fix or replace the URL, or remove the subscription.";
                                };
                              }
                            )
                            ++ lib.optional (settings.mediaStack.qbittorrentAddress != "") (
                              # 0 B/s alone is normal: an idle client with everything complete.
                              # It is a fault only while there is work that should be moving.
                              # metaDL is left out because a dead magnet is Cleanuparr's job.
                              {
                                alert = "QbittorrentStuck";
                                expr = ''max_over_time(qbittorrent_global_download_speed_bytes[6h]) == 0 and on() sum(qbittorrent_torrent_states{name=~"downloading|forcedDL|stalledDL|queuedDL"}) > 0'';
                                "for" = "30m";
                                labels.severity = "warning";
                                annotations = {
                                  summary = "qBittorrent has work but has downloaded nothing for 6h";
                                  description = "Torrents are downloading, stalled or queued, and the download rate has been 0 for 6 hours. Check in this order: Cleanuparr's stall rules (dead torrents holding queue slots), packet loss through the tunnel (`ping -c 20 1.1.1.1` in the guest, not `wg show`), then Prowlarr indexer status. See the queue notes in machines/ernst/microvms/wg-qbittorrent.nix.";
                                };
                              }
                            );
                        }
                      ];
                    })
                  ];
                };

                # One receiver. Grouped by alertname and instance; repeat every 24h.
                services.prometheus.alertmanager = {
                  enable = true;
                  listenAddress = "127.0.0.1";
                  port = ports.alertmanager;
                  configuration = {
                    route = {
                      receiver = "ntfy";
                      group_by = ["alertname" "instance"];
                      group_wait = "30s";
                      group_interval = "5m";
                      repeat_interval = "24h";
                    };
                    receivers = [
                      {
                        name = "ntfy";
                        webhook_configs = [
                          {
                            url = "http://127.0.0.1:${toString ports.ntfyBridge}/hook";
                            send_resolved = true;
                          }
                        ];
                      }
                    ];
                  };
                };

                # alertmanager-ntfy translates Alertmanager's webhook into ntfy headers.
                # The topic is a password: it arrives as a systemd credential, never in the store.
                services.prometheus.alertmanager-ntfy = {
                  enable = true;
                  settings = {
                    http.addr = "127.0.0.1:${toString ports.ntfyBridge}";
                    ntfy = {
                      # Placeholders, overridden by the staged credential.
                      baseurl = "https://ntfy.invalid";
                      notification = {
                        topic = "";
                        priority = ''status == "firing" ? "high" : "default"'';
                        # The module's defaults, restated. A typo in a tag condition crashes the bridge.
                        tags = [
                          {
                            tag = "red_circle";
                            condition = ''status == "firing"'';
                          }
                          {
                            tag = "green_circle";
                            condition = ''status == "resolved"'';
                          }
                        ];
                      };
                    };
                  };
                  extraConfigFiles = [ntfyConfFile];
                };

                # Grafana, behind Traefik and Authelia forward-auth; its own login stays.
                services.grafana = {
                  enable = true;

                  settings = {
                    server = {
                      http_addr = "0.0.0.0";
                      http_port = ports.grafana;
                      # domain/root_url make redirects and OAuth callbacks correct behind the proxy.
                      domain = "grafana.${settings.domain}";
                      root_url = "https://grafana.${settings.domain}/";
                      enforce_domain = false;
                    };

                    security = {
                      admin_user = "admin";
                      admin_password = "$__file{${grafanaPwFile}}";
                      secret_key = "$__file{${grafanaKeyFile}}";
                      disable_gravatar = true;
                      cookie_secure = true;
                    };

                    # Local sign-up off. `auth.generic_oauth.allow_sign_up` below is a different switch and
                    # must be true.
                    users.allow_sign_up = false;
                    "auth.anonymous".enabled = false;

                    # Break-glass: the local login form stays, for when Authelia is down:
                    #   ssh -N -L 3000:[<container mon0 address>]:3000 root@ernst
                    # No signout_redirect_url: a Grafana logout leaves the Authelia session alone.
                    "auth".disable_login_form = false;

                    "auth.generic_oauth" = lib.mkIf oidc.enable {
                      enabled = true;
                      name = "Authelia";
                      icon = "signin";

                      # Must be on for a first OIDC login to create the account.
                      allow_sign_up = true;
                      # Not auto_login: it would redirect the break-glass form to the issuer.
                      auto_login = false;

                      client_id = oidc.clientId;
                      client_secret = "$__file{${grafanaOidcFile}}";

                      # `groups` is what role_attribute_path reads; without it everyone is a Viewer.
                      scopes = "openid profile email groups";

                      auth_url = "${oidc.issuerUrl}/api/oidc/authorization";
                      token_url = "${oidc.issuerUrl}/api/oidc/token";
                      api_url = "${oidc.issuerUrl}/api/oidc/userinfo";

                      # Required by the issuer's client block.
                      use_pkce = true;

                      login_attribute_path = "preferred_username";
                      name_attribute_path = "name";
                      groups_attribute_path = "groups";

                      # Admin group members are Admin, everyone else Viewer. Not strict: a claim mismatch
                      # demotes instead of locking out.
                      role_attribute_path = "contains(groups[*], '${oidc.adminGroup}') && 'Admin' || 'Viewer'";
                      role_attribute_strict = false;
                    };

                    analytics = {
                      reporting_enabled = false;
                      check_for_updates = false;
                    };
                  };

                  # `uid` is pinned on the datasource because the dashboards reference it.
                  provision = {
                    enable = true;

                    datasources.settings = {
                      apiVersion = 1;
                      datasources = [
                        {
                          name = "Prometheus";
                          uid = "clanarchy-prometheus";
                          type = "prometheus";
                          access = "proxy";
                          url = "http://127.0.0.1:${toString ports.prometheus}";
                          isDefault = true;
                        }
                      ];
                    };

                    dashboards.settings = {
                      apiVersion = 1;
                      providers = [
                        {
                          name = "clanarchy";
                          type = "file";
                          # Dashboards are code; UI edits would be lost.
                          allowUiUpdates = false;
                          options = {
                            path = dashboardDir;
                            foldersFromFilesStructure = true;
                          };
                        }
                      ];
                    };
                  };
                };

                # curl and dig for testing reachability and resolution from inside.
                environment.systemPackages = with pkgs; [curl dnsutils];
                documentation.enable = false;
                documentation.nixos.enable = false;
              };
            };
          }

          # mkIf on the whole block: on the value alone the generator is materialised anyway
          # (`clan vars check` reports it missing); `optionalAttrs` instead is infinite recursion.
          (lib.mkIf ntfyAuth {
            clan.core.vars.generators.zfs-ntfy-token.files."token".restartUnits = [
              "monitoring-secrets.service"
              "container@monitoring.service"
            ];
          })

          # OIDC wiring, same mkIf-on-a-block shape. The hashed half's restartUnits live in
          # containers/authelia.nix.
          (lib.mkIf oidc.enable {
            assertions = [
              {
                assertion = oidc.issuerUrl != "";
                message = ''
                  @clanarchy/monitoring: authelia.oidc.enable is set but
                  authelia.oidc.issuerUrl is empty.  Grafana would be configured
                  with auth_url = "/api/oidc/authorization", which is a relative
                  URL Grafana accepts and then cannot redirect to.  Set it to the
                  issuer's base URL (e.g. "https://auth.goclan.org") in clan.nix.
                '';
              }
            ];

            clan.core.vars.generators.${oidc.secretGenerator}.files.${oidc.secretFile}.restartUnits = [
              "monitoring-secrets.service"
              "container@monitoring.service"
            ];
          })
        ];
    };
  };
}
