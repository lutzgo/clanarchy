# Firefly III: the household ledger at finance.goclan.org. Authelia (2FA, lgo and sgo) in front; Firefly's
# remote-user login trusts `X-Firefly-User`, which Traefik sets to one constant after Authelia,
# so everyone allowed in shares one Firefly account (Firefly keeps data per user).
# The container firewall admits only Traefik, so no one else can present that header.
# The data importer (finance-import.goclan.org, LAN, lgo only) pulls the bank accounts through
# Enable Banking; a configuration saved in importDir is imported again every morning.
{
  config,
  pkgs,
  lib,
  ...
}: let
  traefikAddr = "10.0.90.12";
  port = 80;
  uid = 3047;
  hostName = "finance.goclan.org";
  importHost = "finance-import.goclan.org";
  stateRoot = "/srv/state/firefly";
  importerUid = 3049;
  importerState = "/srv/state/firefly-importer";
  importDir = "/var/lib/firefly-iii-data-importer/auto";
  secretsDir = "/run/firefly-secrets";
  keyGen = config.clan.core.vars.generators.firefly-app-key;
  impGen = config.clan.core.vars.generators.firefly-importer;
  restart = ["firefly-secrets.service" "container@firefly.service"];

  # Bank consents (PSD2) end after 90 days. The check asks Enable Banking for each saved import's
  # session and reminds over ntfy; a renewed configuration dropped into inboxDir replaces the old one.
  autoDirHost = "${importerState}/auto";
  inboxDir = "${importerState}/inbox";
  owners = {
    dkb = "Lutz";
    sgo = "Sarinah";
  };
  ntfy = config.clanarchy.zfs.ntfy;
  ntfyEnv = ''
    NTFY_SPLIT=${ntfy.splitScript}
    NTFY_URL_FILE=${config.clan.core.vars.generators.zfs-ntfy.files."url".path}
    NTFY_TOKEN_FILE=${lib.optionalString ntfy.auth.enable config.clan.core.vars.generators.zfs-ntfy-token.files."token".path}
    notify() {
      local title=$1 msg=$2 split base topic auth=()
      [ -r "$NTFY_URL_FILE" ] || { echo "(no ntfy) $title: $msg"; return 0; }
      split=$("$NTFY_SPLIT" "$NTFY_URL_FILE") || { echo "(ntfy url unusable) $title"; return 0; }
      base=''${split% *}; topic=''${split#* }
      [ -n "$NTFY_TOKEN_FILE" ] && [ -r "$NTFY_TOKEN_FILE" ] && auth=(-H "Authorization: Bearer $(tr -d '[:space:]' < "$NTFY_TOKEN_FILE")")
      curl -fsS -m 15 --retry 3 --retry-all-errors --retry-delay 5 "''${auth[@]}" -H "Title: $title" -H "Tags: bank" \
        --data-binary "$msg" "$base/$topic" > /dev/null || echo "ntfy publish failed: $title"
    }
    owner() {
      case "$(basename "$1" .json)" in
        ${lib.concatStrings (lib.mapAttrsToList (k: v: "${k}) echo ${lib.escapeShellArg v} ;; ") owners)}
        *) basename "$1" .json ;;
      esac
    }
  '';
  renewSteps = owner: ''
    1. finance-import.goclan.org → Start over → Enable Banking → DKB; ${owner} meldet sich bei DKB an.
    2. Bisherige Konten wählen (kein neues Konto, kein Saldo) bis „Submit the data“ – dort NICHT „Start job“.
    3. „Download configuration file“, dann: scp <Datei> root@ernst:${inboxDir}/'';
in {
  systemd.tmpfiles.rules = ["d ${inboxDir} 0700 root root -"];

  systemd.services.firefly-consent-check = {
    description = "Remind before the bank consents of the Firefly import expire";
    after = ["network-online.target"];
    wants = ["network-online.target"];
    path = [pkgs.openssl pkgs.jq pkgs.curl pkgs.coreutils];
    serviceConfig.Type = "oneshot";
    script = ''
      set -euo pipefail
      ${ntfyEnv}
      shopt -s nullglob
      t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
      umask 077
      app=$(cat ${impGen.files."eb-app-id".path})
      { echo "-----BEGIN PRIVATE KEY-----"; fold -w64 ${impGen.files."eb-key".path}; echo; echo "-----END PRIVATE KEY-----"; } > "$t/key.pem"
      b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
      now=$(date +%s)
      head=$(printf '{"typ":"JWT","alg":"RS256","kid":"%s"}' "$app" | b64url)
      body=$(printf '{"iss":"enablebanking.com","aud":"api.enablebanking.com","iat":%d,"exp":%d}' "$now" $((now + 3600)) | b64url)
      jwt="$head.$body.$(printf '%s.%s' "$head" "$body" | openssl dgst -sha256 -sign "$t/key.pem" -binary | b64url)"
      for f in ${autoDirHost}/*.json; do
        who=$(owner "$f")
        sid=$(jq -r '.enable_banking_sessions[0] // empty' "$f")
        session=$(curl -fsS -m 30 -H "Authorization: Bearer $jwt" "https://api.enablebanking.com/sessions/$sid" || echo '{}')
        status=$(jq -r '.status // "UNKNOWN"' <<< "$session")
        until=$(jq -r '.access.valid_until // empty' <<< "$session")
        days=-1
        [ -n "$until" ] && days=$(( ($(date -d "$until" +%s) - now) / 86400 ))
        echo "$who: $status, valid until ''${until:-?}, $days days"
        steps="${renewSteps "$who"}"
        if [ "$status" != AUTHORIZED ] || [ "$days" -lt 1 ]; then
          notify "DKB-Zugang $who abgelaufen" "Der Bankimport für $who läuft nicht mehr ($status). Erneuern:
      $steps"
        else
          case "$days" in 14 | 7 | 3 | 1)
            notify "DKB-Zugang $who: noch $days Tage" "Läuft am $(date -d "$until" +%d.%m.%Y) ab. Erneuern:
      $steps" ;;
          esac
        fi
      done
    '';
  };
  systemd.timers.firefly-consent-check = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "*-*-* 09:00";
      Persistent = true;
    };
  };

  # A renewed configuration: its accounts map to the same Firefly accounts as one saved file, so that
  # file takes over the new consent and mapping and keeps its own date range and duplicate settings.
  systemd.paths.firefly-consent-inbox = {
    wantedBy = ["paths.target"];
    pathConfig.DirectoryNotEmpty = inboxDir;
  };
  systemd.services.firefly-consent-inbox = {
    description = "Take a renewed bank consent into the Firefly auto-import";
    path = [pkgs.jq pkgs.curl pkgs.coreutils];
    serviceConfig.Type = "oneshot";
    script = ''
      set -euo pipefail
      ${ntfyEnv}
      shopt -s nullglob
      for new in ${inboxDir}/*; do
        target=""
        if jq -e '.enable_banking_sessions | length > 0' "$new" > /dev/null 2>&1; then
          for f in ${autoDirHost}/*.json; do
            if jq -e --slurpfile n "$new" '[.accounts[]] as $old | ($old - [$n[0].accounts[]] | length) < ($old | length)' "$f" > /dev/null; then
              target=$f
            fi
          done
        fi
        if [ -z "$target" ]; then
          notify "DKB-Erneuerung nicht übernommen" "$(basename "$new") passt zu keinem gespeicherten Import (keine Enable-Banking-Sitzung oder andere Firefly-Konten)."
          rm -f "$new"; continue
        fi
        jq --slurpfile n "$new" '.accounts = $n[0].accounts | . + ($n[0] | with_entries(select(.key | startswith("enable_banking_"))))' \
          "$target" > "$target.new"
        install -m 0600 -o ${toString importerUid} -g ${toString importerUid} "$target.new" "$target"
        rm -f "$target.new" "$new"
        notify "DKB-Zugang $(owner "$target") erneuert" "Der tägliche Import nutzt ab morgen 06:30 die neue Freigabe."
      done
    '';
  };

  # Generated once; changing it makes the stored data undecryptable.
  clan.core.vars.generators.firefly-app-key = {
    files."app-key" = {
      secret = true;
      restartUnits = ["firefly-secrets.service" "container@firefly.service"];
    };
    runtimeInputs = [pkgs.coreutils];
    script = ''
      set -euo pipefail
      printf 'base64:%s' "$(head -c 32 /dev/urandom | base64 -w0)" > "$out/app-key"
    '';
  };

  # Enable Banking signs every API call with the application's RSA key.
  clan.core.vars.generators.firefly-importer = {
    files."eb-app-id" = {
      secret = true;
      restartUnits = restart;
    };
    files."eb-key" = {
      secret = true;
      restartUnits = restart;
    };
    files."token" = {
      secret = true;
      restartUnits = restart;
    };
    prompts."eb-app-id" = {
      description = "Enable Banking application ID (enablebanking.com control panel -> API applications)";
      type = "line";
    };
    prompts."eb-key" = {
      description = "Enable Banking private key: the whole .pem file downloaded when the application was created";
      # Not hidden: the hidden variant wants the PEM pasted twice and identical.
      type = "multiline";
    };
    prompts."token" = {
      description = "Firefly III personal access token for the data importer (finance.goclan.org: person icon -> OAuth-Token, name it importer)";
      type = "hidden";
    };
    runtimeInputs = [pkgs.coreutils pkgs.gnused pkgs.openssl];
    # The importer takes the key as one base64 line (PKCS#8 body), which an env file can carry.
    script = ''
      set -euo pipefail
      id=$(tr -d ' \n' < "$prompts/eb-app-id")
      [ -n "$id" ] || { echo "empty application ID" >&2; exit 1; }
      printf '%s' "$id" > "$out/eb-app-id"
      openssl pkey -in "$prompts/eb-key" | sed '/-----/d' | tr -d '\n' > "$out/eb-key"
      [ -s "$out/eb-key" ] || { echo "not a private key" >&2; exit 1; }
      t=$(tr -d '\n' < "$prompts/token")
      [ -n "$t" ] || { echo "empty token" >&2; exit 1; }
      printf '%s' "$t" > "$out/token"
    '';
  };

  clanarchy.containers.firefly = {
    enable = true;
    mac = "02:00:00:90:00:1c";
    stateDirs = [
      {
        path = stateRoot;
        owner = uid;
        group = uid;
        mode = "0710";
      }
      {
        path = importerState;
        owner = importerUid;
        group = importerUid;
        mode = "0700";
      }
    ];
    secrets."firefly.env" = {
      APP_KEY = {
        file = keyGen.files."app-key".path;
        required = true;
      };
      EB_APP_ID.file = impGen.files."eb-app-id".path;
      EB_KEY.file = impGen.files."eb-key".path;
      IMPORTER_TOKEN.file = impGen.files."token".path;
    };
    bindMounts."/var/lib/firefly-iii" = {
      hostPath = stateRoot;
      isReadOnly = false;
    };
    bindMounts."/var/lib/firefly-iii-data-importer" = {
      hostPath = importerState;
      isReadOnly = false;
    };
    # mneme's leg for the agent's finance tools (API with a personal access token).
    ula = [
      {
        veth = "fin0";
        hostAddress6 = "fdca:fe9a::1";
        localAddress6 = "fdca:fe9a::2";
      }
    ];
    allowFrom = [
      {
        peer = traefikAddr;
        inherit port;
      }
      {
        peer = "fdca:fe9a::1";
        inherit port;
      }
    ];

    config = {
      lib,
      config,
      ...
    }: {
      time.timeZone = "Europe/Berlin";
      # Firefly formats amounts with setlocale(de_DE); without it every page warns.
      i18n.supportedLocales = ["en_US.UTF-8/UTF-8" "de_DE.UTF-8/UTF-8"];
      users.users.firefly-iii.uid = uid;
      users.groups.firefly-iii.gid = uid;
      users.users.firefly-iii-data-importer.uid = importerUid;
      users.groups.firefly-iii-data-importer.gid = importerUid;
      # The importer reaches Firefly's API on this container's own nginx.
      networking.hosts."127.0.0.1" = [hostName];

      services.firefly-iii-data-importer = {
        enable = true;
        # DKB books every card payment against one clearing IBAN, and Firefly matches payees by IBAN
        # first: all merchants collapsed into the first one created. Dropped, the merchant name decides.
        # A transfer between two imported own accounts arrives from both; only the sender books it.
        package = pkgs.firefly-iii-data-importer.overrideAttrs (old: {
          patches = (old.patches or []) ++ [./firefly-importer-card-iban.patch ./firefly-importer-own-transfers.patch];
        });
        enableNginx = true;
        virtualHost = importHost;
        settings = {
          APP_URL = "https://${importHost}";
          TRUSTED_PROXIES = traefikAddr;
          TZ = "Europe/Berlin";
          FIREFLY_III_URL = "http://${hostName}";
          VANITY_URL = "https://${hostName}";
          FIREFLY_III_ACCESS_TOKEN_FILE = "/run/firefly-importer/token";
          ENABLE_BANKING_APP_ID_FILE = "/run/firefly-importer/eb-app-id";
          ENABLE_BANKING_PRIVATE_KEY_FILE = "/run/firefly-importer/eb-key";
          IMPORT_DIR_ALLOWLIST = importDir;
        };
      };
      systemd.services.firefly-iii-data-importer-setup.serviceConfig.ExecStartPre = [
        "+${pkgs.writeShellScript "firefly-importer-secrets" ''
          set -eu
          . ${secretsDir}/firefly.env
          install -d -m 0750 -o firefly-iii-data-importer -g firefly-iii-data-importer /run/firefly-importer
          printf '%s' "''${IMPORTER_TOKEN:-}" > /run/firefly-importer/token
          printf '%s' "''${EB_APP_ID:-}" > /run/firefly-importer/eb-app-id
          printf '%s' "''${EB_KEY:-}" > /run/firefly-importer/eb-key
          chown firefly-iii-data-importer: /run/firefly-importer/*
          chmod 0400 /run/firefly-importer/*
          install -d -m 0700 -o firefly-iii-data-importer -g firefly-iii-data-importer ${importDir}
        ''}"
      ];

      # Imports every saved configuration (JSON from the importer's last step) in importDir.
      systemd.services.firefly-importer-auto = {
        description = "Import the bank accounts into Firefly III";
        requires = ["firefly-iii-data-importer-setup.service"];
        after = ["firefly-iii-data-importer-setup.service" "phpfpm-firefly-iii.service"];
        serviceConfig = {
          Type = "oneshot";
          User = "firefly-iii-data-importer";
          Group = "firefly-iii-data-importer";
          WorkingDirectory = config.services.firefly-iii-data-importer.package;
        };
        # The importer exits 1 whenever any line was refused, and it refuses every transaction it
        # already has (a115) and DKB's zero-amount statements (monthly notices, quarterly Abrechnung). Success = every file converted
        # and every reported error one of those two.
        path = [pkgs.gnugrep pkgs.gawk pkgs.findutils];
        script = ''
          files=$(find ${importDir} -maxdepth 1 -name '*.json' | wc -l)
          if [ "$files" -eq 0 ]; then
            echo "no saved import configuration in ${importDir}"
            exit 0
          fi
          rc=0
          out=$(${config.services.firefly-iii-data-importer.package}/artisan importer:auto-import ${importDir} 2>&1) || rc=$?
          printf '%s\n' "$out" | grep -v 'production.DEBUG' || true
          [ "$rc" -eq 0 ] && exit 0
          converted=$(printf '%s\n' "$out" | grep -c '^Done converting from file' || true)
          reported=$(printf '%s\n' "$out" | awk '/Array contains [0-9]+ error/ {n += $(NF-1)} END {print n + 0}')
          known=$(printf '%s\n' "$out" | grep -cE '^Import index [0-9]+: \[a115\]: There is already a (\(deleted\) )?transaction' || true)
          conv=$(printf '%s\n' "$out" | grep -cE '^Conversion index \(error\)' || true)
          notices=$(printf '%s\n' "$out" | grep -cE '^Conversion index \(error\) .*\("(Pflichtinformation|Entgeltinformation|Abrechnung [0-9.]+) siehe Anlage .* has an amount of zero and has been ignored' || true)
          echo "files $files/$converted converted; import errors $reported, already booked $known; conversion errors $conv, statement notices $notices"
          [ "$converted" -eq "$files" ] && [ "$reported" -eq "$known" ] && [ "$conv" -eq "$notices" ] && exit 0
          exit "$rc"
        '';
      };
      systemd.timers.firefly-importer-auto = {
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = "*-*-* 06:30";
          Persistent = true;
          RandomizedDelaySec = "15m";
        };
      };

      services.firefly-iii = {
        enable = true;
        enableNginx = true;
        virtualHost = hostName;
        settings = {
          APP_URL = "https://${hostName}";
          APP_KEY_FILE = "/run/firefly-key/app-key";
          DB_CONNECTION = "sqlite";
          TZ = "Europe/Berlin";
          DEFAULT_LANGUAGE = "de_DE";
          DEFAULT_LOCALE = "equal";
          TRUSTED_PROXIES = traefikAddr;
          AUTHENTICATION_GUARD = "remote_user_guard";
          AUTHENTICATION_GUARD_HEADER = "HTTP_X_FIREFLY_USER";
          AUTHENTICATION_GUARD_EMAIL = "HTTP_X_FIREFLY_USER";
        };
      };

      # The setup job reads the key from a file its own user can read.
      systemd.services.firefly-iii-setup.serviceConfig.ExecStartPre = [
        "+${pkgs.writeShellScript "firefly-app-key" ''
          set -eu
          . ${secretsDir}/firefly.env
          install -d -m 0750 -o firefly-iii -g firefly-iii /run/firefly-key
          printf '%s' "$APP_KEY" > /run/firefly-key/app-key
          chown firefly-iii:firefly-iii /run/firefly-key/app-key
          chmod 0400 /run/firefly-key/app-key
        ''}"
      ];
    };
  };
}
