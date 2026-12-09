# roles.search: SearXNG in an nspawn container, the stack's only door to the internet.
# Egress is the normal VLAN 90 path (no VPN: datacenter exits get search engines to block it).
# No hostname and no Traefik route: only Open WebUI and mneme call it.
{lib, ...}: {
  description = "SearXNG in an nspawn container on VLAN 90. No hostname; one permitted client.";

  interface.options = {
    mac = lib.mkOption {
      type = lib.types.str;
      example = "02:00:00:90:00:10";
      description = ''
        Container eth0 MAC, from machines/ernst/allocations.nix. The UDM DHCP reservation keys
        on it and must lie inside the 10.0.90.6-.254 pool.
      '';
    };
    uid = lib.mkOption {
      type = lib.types.int;
      description = ''
        Static uid/gid, from machines/ernst/allocations.nix. Owns nothing on the host; pinned
        so the process is attributable there.
      '';
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 8888;
      description = ''
        SearXNG's listener inside the container.
      '';
    };
    allowedSource = lib.mkOption {
      type = lib.types.str;
      example = "10.0.90.23";
      description = ''
        The one VLAN 90 address permitted to reach `port`: Open WebUI's. A wrong value shows as
        a search that times out with nothing logged.
      '';
    };

    engineKeepOnly = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        # Measured on ernst; see the option description.
        "bing" # 10 results, every attempt. The reliable primary
        "yandex" # 15, the best quality measured — nhs.uk et al
        "encyclosearch" # 15, encyclopedic (wikipedia, handwiki)
        "mwmbl" # 30, independent open crawler
        "brave" # INTERMITTENT — see below. Free when it fails
      ];
      description = ''
        Engines this instance may contact, by SearXNG `name`. Rendered into `keep_only`, which
        filters the default set; a misspelt name is dropped silently. Each engine widens what a
        hostile response can reach, and each one takes a slot in the top results of every query.
        Measured from ernst: bing, yandex, encyclosearch and mwmbl answer; brave answers
        intermittently (429); duckduckgo, startpage, qwant, mojeek and google are blocked or
        return nothing; wikipedia and wikidata only fill infoboxes, which Open WebUI ignores.
        Re-measure after changes: an engine in `unresponsive_engines` on every query adds nothing.
          systemd-run --machine=openwebui --collect --pipe -q -- \
            curl -s 'http://10.0.90.24:8888/search?q=test&format=json' \
            | jq -rc '{n:(.results|length), unresp:.unresponsive_engines}'
      '';
    };

    engineOverrides = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      default = [
        # These engines are `disabled: true` upstream; keep_only alone would leave them unqueried.
        {
          name = "bing";
          disabled = false;
        }
        {
          name = "yandex";
          disabled = false;
        }
        {
          name = "encyclosearch";
          disabled = false;
        }
        {
          name = "mwmbl";
          disabled = false;
        }
      ];
      description = ''
        Per-engine overrides, merged by name over what `engineKeepOnly` kept. A name that was
        not kept is appended as a new engine, so keep the two lists in step.
      '';
    };

    requestTimeout = lib.mkOption {
      type = lib.types.float;
      default = 5.0;
      description = ''
        `outgoing.request_timeout` in seconds. A latency budget: engines slower than this are
        dropped from the answer.
      '';
    };
  };

  perInstance = {settings, ...}: {
    nixosModule = {
      config,
      pkgs,
      lib,
      ...
    }: let
      vethName = "vb-searxng";
      # Derived from the container name, as the container module does.
      secretsDir = "${config.clanarchy.containerDefaults.secretsRoot}/searxng-secrets";
      secretGen = config.clan.core.vars.generators.searxng-secret;

      # mneme's leg into the container. The veth name is host-global.
      webVeth = "web0";
      webHost = "fdca:fe94::1";
      webCont = "fdca:fe94::2";
    in {
      # Its own generator: adding a file to an existing generator rotates its other secrets.
      clan.core.vars.generators.searxng-secret = {
        files."searxng-secret".secret = true;
        files."searxng-secret".restartUnits = ["searxng-secrets.service" "container@searxng.service"];

        runtimeInputs = [pkgs.openssl pkgs.coreutils];
        script = ''
          set -euo pipefail
          # hex, not base64: this value is substituted into a YAML document
          # by envsubst, and an alphabet with no quoting-significant
          # characters cannot produce a settings.yml that parses
          # differently than intended.
          openssl rand -hex 32 | tr -d '\n' > "$out/searxng-secret"
        '';
      };

      clanarchy.containers.searxng = {
        enable = true;
        mac = settings.mac;

        # No uid pin: users.users.searx below declares the user in full.

        # Required: an empty value would run SearXNG with an empty signing key and look healthy.
        # Passed as an EnvironmentFile so the key never lands in the store.
        secrets."searxng.env".SEARXNG_SECRET = {
          file = secretGen.files."searxng-secret".path;
          required = true;
        };

        # mneme's leg, inward: it searches through this container.
        ula = [
          {
            veth = webVeth;
            hostAddress6 = webHost;
            localAddress6 = webCont;
          }
        ];

        # Two sources, one port: Open WebUI over VLAN 90, mneme over the ULA leg.
        allowFrom = [
          {
            peer = settings.allowedSource;
            port = settings.port;
          }
          {
            peer = webHost;
            port = settings.port;
          }
        ];

        config = {
          config,
          lib,
          pkgs,
          ...
        }: {
          time.timeZone = "Europe/Berlin";

          users.users.searx = {
            isSystemUser = true;
            group = "searx";
            uid = settings.uid;
          };
          users.groups.searx.gid = settings.uid;

          # Hardening (nixpkgs ships none), verified with a real query.
          # Suspect MemoryDenyWriteExecute first if a searxng bump fails to start.
          # No IPAddressDeny: engine addresses are CDN-hosted; the inbound firewall is the boundary.
          systemd.services.searx.serviceConfig = {
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            PrivateUsers = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            ProtectHostname = true;
            ProtectProc = "invisible";
            ProcSubset = "pid";
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            LockPersonality = true;
            MemoryDenyWriteExecute = true;
            RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
            SystemCallArchitectures = "native";
            SystemCallFilter = ["@system-service" "~@privileged" "~@resources"];
            CapabilityBoundingSet = [""];
            AmbientCapabilities = [""];
            UMask = "0077";
          };

          # searx-init writes /run/searx and handles the secret; `full` because it must write there.
          systemd.services.searx-init.serviceConfig = {
            NoNewPrivileges = true;
            ProtectSystem = "full";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            ProtectHostname = true;
            ProtectProc = "invisible";
            ProcSubset = "pid";
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            LockPersonality = true;
            RestrictAddressFamilies = ["AF_UNIX"];
            SystemCallArchitectures = "native";
            SystemCallFilter = ["@system-service" "~@privileged" "~@resources"];
            CapabilityBoundingSet = [""];
            AmbientCapabilities = [""];
            UMask = "0077";
          };

          services.searx = {
            enable = true;

            environmentFile = "${secretsDir}/searxng.env";

            # Off: the limiter's bot detection would block the only client (Open WebUI's "RAG Bot" UA).
            redisCreateLocally = false;

            settings =
              {
                # json is required: Open WebUI always asks for format=json and gets 403 without it.
                # html stays for debugging over an ssh forward.
                search.formats = ["html" "json"];

                # Pinned off: autocomplete is an outbound request per keystroke.
                search.autocomplete = "";

                server = {
                  port = settings.port;
                  # `::` serves both consumers: Open WebUI over IPv4, mneme over the IPv6-only leg.
                  # Depends on net.ipv6.bindv6only = 0.
                  bind_address = "::";

                  # Substituted by searx-init; never in the store.
                  secret_key = "$SEARXNG_SECRET";

                  limiter = false; # see redisCreateLocally above
                  public_instance = false;

                  # Off: the proxy would fetch thumbnails from arbitrary hosts.
                  image_proxy = false;
                };

                use_default_settings.engines.keep_only = settings.engineKeepOnly;

                outgoing.request_timeout = settings.requestTimeout;

                # No suffix: it would fingerprint this instance.
                outgoing.useragent_suffix = "";
              }
              // lib.optionalAttrs (settings.engineOverrides != []) {
                engines = settings.engineOverrides;
              };
          };
        };
      };
    };
  };
}
