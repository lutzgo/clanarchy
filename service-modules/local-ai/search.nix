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
        Container eth0 MAC, allocated in
        machines/ernst/allocations.nix.  The UDM-Pro DHCP reservation keys on
        this, and the reservation must be INSIDE the 10.0.90.6–.254 pool —
        UniFi accepts one outside it and then silently hands out a pool lease
        instead, which M2b, M5 and M6 each lost a round to.
      '';
    };
    uid = lib.mkOption {
      type = lib.types.int;
      description = ''
        Static uid/gid, allocated in machines/ernst/allocations.nix.

        NOTHING ON THE HOST IS OWNED BY IT, which is worth saying because
        every other uid in that table exists to own something.  THIS ROLE HAS
        NO `stateDir` OPTION AT ALL — nixpkgs' searx module declares no
        StateDirectory, regenerates its settings into /run/searx on every
        start, and the container bind-mounts only its secret, read-only.  It
        is pinned anyway so that a process visible on the host
        — nspawn passes uids through unmapped — is attributable to a service
        rather than to an arbitrary number the container allocated.
      '';
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 8888;
      description = ''
        SearXNG's listener inside the container.  8888 is upstream's own
        default and there is no reason to move it — nothing else lives in
        this netns.
      '';
    };
    allowedSource = lib.mkOption {
      type = lib.types.str;
      example = "10.0.90.23";
      description = ''
        The ONE address permitted to reach `port`.  Open WebUI's VLAN 90
        address, and nothing else on that VLAN — including the qBittorrent
        microvm, which is one layer-2 hop away on this same bridge and whose
        frames therefore never pass the UDM-Pro where a gateway rule could
        filter them.  Same reasoning as `proxyAddress` on the webui role and
        as traefikAddr in containers/arr/.

        ernst's host firewall drops unmatched traffic silently, so a wrong
        value here presents as a search that times out with nothing logged on
        either side.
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
        The engines this instance may contact, as SearXNG `name` fields.
        Rendered into `use_default_settings.engines.keep_only`, which
        FILTERS THE DEFAULT SET DOWN rather than adding to it: engines not
        named here do not exist in the running instance at all.

        Verified against the shipped `searx/settings.yml` and
        `searx/settings_loader.py` in this nixpkgs' searxng
        (0-unstable-2026-05-16), not from a docs page.  `keep_only` matches on
        `engine.get('name')` — the NAME, not the shortcut — and it is applied
        BEFORE the user `engines` list is merged, which is why the two
        default-disabled entries below can be re-enabled in `engineOverrides`
        only because they also appear here.  An engine named here that does
        not exist upstream is silently dropped, so a typo removes an engine
        rather than failing the build.

        THIS IS THE FIRST OF THE TWO THINGS THAT MAKE nspawn DEFENSIBLE for a
        service that fetches from the internet: the set of hosts it can reach
        is declared here and is short.  Adding an engine widens what a
        hostile response can reach a Python parser through, so it is an
        edit that deserves the same attention as opening a port.

        ── THIS LIST IS MEASURED.  THE FIRST ONE SHIPPED WAS NOT, AND IT
           RETURNED ZERO RESULTS FOR EVERY QUERY ──────────────────────────

        M20 first shipped `duckduckgo, brave, startpage, mojeek, qwant,
        wikipedia, wikidata`, reasoned from what a household instance "should"
        use and explicitly flagged as unverified.  Every one of the four real
        web engines in it is blocked from ernst's address.  Measured
        2026-09-10, first request after a clean restart:

          duckduckgo   CAPTCHA
          startpage    CAPTCHA
          qwant        access denied  (403)
          brave        too many requests  (429)
          mojeek       access denied  (403)

        `number_of_results: 0`, three times in a row, twenty seconds apart.
        The feature was fully deployed, healthy, firewalled correctly, JSON
        enabled — and answered nothing.  Exactly the shape M21's six defects
        had.

        The replacements were found by enabling ~26 candidates and querying
        each one alone.  What actually answers:

          bing           10 results, every attempt      ← the primary
          yandex         15, best quality measured
          encyclosearch  15, encyclopedic
          mwmbl          30, independent crawler
          wiby           12, but old-web pages — poor relevance for health
          quark          10, mostly Chinese-language
          searchmysite    7, personal websites only — very niche

        GOOGLE IS ABSENT, AND NOT FOR THE REASON FIRST GIVEN.  The original
        note said it was excluded because it is the engine most likely to
        CAPTCHA a self-hosted metasearcher.  That reasoning was sound and the
        conclusion was untested; when tested, Google returns `results: 0` with
        NO entry in `unresponsive_engines` at all — it answers, and the parser
        extracts nothing.  It is absent because it does not work, which is a
        stronger reason than the one guessed.

        BRAVE IS KEPT DESPITE BEING UNRELIABLE, deliberately.  It 429s under
        any sustained use, but immediately after a `searx.service` restart it
        answered with the best sources in the whole exercise (Mayo Clinic,
        Cleveland Clinic, NIH ODS).  A 429 comes back fast and SearXNG just
        lists it unresponsive, so an engine that sometimes works and never
        costs more than a fast rejection is worth carrying.  Do not read its
        presence as a claim that it is dependable.

        WIKIPEDIA AND WIKIDATA WERE REMOVED, and this one is not about
        blocking — it is about the consumer.  They answer, but they return
        their content in `infoboxes`, NOT in `results`, and Open WebUI reads
        `payload.get('results', [])` and nothing else
        (retrieval/web/searxng.py).  Verified directly: `?q=Vitamin D
        &engines=wikipedia` returns `results: 0` with a populated infobox.  So
        they contributed nothing to this consumer at any point and were pure
        latency.  A different client that reads infoboxes would want them back.

        ── RESULT QUALITY, MEASURED AFTER THE FIX.  KNOWN AND ACCEPTED ───

        The set above returns 181 results for "how safe is a vitamin D
        supplement", which is not the interesting number.  `searchResultCount`
        on the webui role sends the model only the top FIVE by score, and
        SearXNG's scores here are nearly all 1.0 — position-and-count based,
        with each engine contributing its own list.  So ranking gives almost
        no discrimination and the top five is effectively a round-robin across
        engines: EVERY ENGINE IN THIS LIST SPENDS A SLOT ON EVERY QUERY.  That
        is the real cost of adding one, and it is not visible in a result
        count.

        BING READS THE WORD "safe" AS THE SAFe ACRONYM, reproducibly.  Both
        "how safe is a vitamin D supplement" and "is it safe to take magnesium
        daily" put framework.scaledagile.com and the German Wikipedia article
        on Scaled Agile Framework into the top five.

        IT IS NOT A BROKEN ENGINE and was checked before being written off:
        "how to bake sourdough bread" returns sourdough sites and "linux
        kernel scheduler" returns Linux sites, so the query IS reaching bing.
        It is genuinely bing's reading of a common English word — which makes
        it unfixable from here, and the reason this is a note rather than a
        removal.  Bing is kept for coverage: it answers every time, and the
        alternative is a set of four in which two are intermittent.

        The engines are NOT equal in quality, measured over health queries:
        yandex is consistently the best (nhs.uk, verywellhealth.com), mwmbl is
        better than its low profile suggests (examine.com, greatist.com), and
        encyclosearch is reliable for anything factual.  If the top five is
        ever too noisy in practice, RAISE `searchResultCount` before removing
        an engine — a sixth and seventh slot cost a few hundred tokens and
        reach past the round-robin, whereas dropping an engine loses whatever
        it alone was finding.

        RE-MEASURE AFTER ANY CHANGE, and after a few months regardless —
        engine blocking moves.  Anything listed here that shows up in
        `unresponsive_engines` on every query is contributing nothing:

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
        Per-engine overrides, merged BY NAME over whatever `engineKeepOnly`
        left standing (`update_settings` in searx/settings_loader.py).  An
        entry whose name survived the filter is merged into it; an entry
        whose name did not is APPENDED as a new engine definition, which is
        almost never what is wanted — so keep the two lists in step.
      '';
    };

    requestTimeout = lib.mkOption {
      type = lib.types.float;
      default = 5.0;
      description = ''
        `outgoing.request_timeout`, seconds.

        This is a latency budget for a human waiting on a chat reply, not a
        correctness setting: SearXNG returns whatever answered in time and
        lists the rest under `unresponsive_engines`, so a slow engine costs
        results rather than the query.  Upstream's default is 3.0, which
        drops engines that would have answered; 5.0 trades a slower worst
        case for fewer holes.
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
