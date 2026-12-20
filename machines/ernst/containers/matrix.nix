# Matrix homeserver (continuwuity) for the household and the Hermes agent. Federated, and reached
# from the LAN and the internet through Traefik at matrix.goclan.org (an API-token host; ledger L28).
# On first start `matrix-accounts` creates @lgo (the first account becomes server admin)
# and then the agents' @hermes, @hermes-sgo and @hermes-go; further accounts register with the registration token.
{
  config,
  pkgs,
  lib,
  ...
}: let
  traefikAddr = "10.0.90.12";
  port = 6167;
  uid = 3046;
  serverName = "matrix.goclan.org";
  stateRoot = "/srv/state/matrix";
  # Signal bridge: a linked device of the person's Signal account; its chats become Matrix rooms.
  # Registered once with `!admin appservices register` (continuwuity has no registration file).
  signalUid = 3050;
  signalState = "/srv/state/matrix-signal";
  signalPort = 29328;
  # Google Messages bridge: the phone's SMS/RCS, paired like Messages for Web (QR code). The phone
  # stays the sender and must be online. No NixOS module exists, so the unit is below and follows
  # nixpkgs' mautrix-signal module; registered once with `!admin appservices register`.
  gmUid = 3051;
  gmState = "/srv/state/matrix-gmessages";
  gmPort = 29336;
  secretsDir = "/run/matrix-secrets";
  gen = config.clan.core.vars.generators.matrix-accounts;
  restart = ["matrix-secrets.service" "container@matrix.service"];
  # Generated, never typed. Read one with: clan vars get ernst matrix-accounts/<file>
  # register <user> <password> <token>...: tries each token until one is accepted.
  registerFn = ''
    register() {
      user=$1 pass=$2; shift 2
      if [ "$(curl -s "$base/_matrix/client/v3/register/available?username=$user" | jq -r '.errcode // empty')" = M_USER_IN_USE ]; then
        echo "@$user exists"; return 0
      fi
      for token in "$@"; do
        [ -n "$token" ] || continue
        api=$base/_matrix/client/v3/register
        ask=$(jq -n --arg u "$user" --arg p "$pass" '{username: $u, password: $p, inhibit_login: true}')
        session=$(curl -s -X POST -H 'content-type: application/json' -d "$ask" "$api" | jq -r '.session // empty')
        [ -n "$session" ] || continue
        answer=$(curl -s -X POST -H 'content-type: application/json' "$api" -d "$(jq -n --arg u "$user" --arg p "$pass" \
          --arg s "$session" --arg t "$token" \
          '{username: $u, password: $p, inhibit_login: true, auth: {type: "m.login.registration_token", token: $t, session: $s}}')")
        if jq -e '.user_id' <<< "$answer" > /dev/null; then echo "@$user created"; return 0; fi
      done
      echo "@$user: no token was accepted" >&2; return 1
    }
  '';
  random = name: ''openssl rand -base64 30 | tr -d '\n/+=' > "$out/${name}"'';
in {
  clan.core.vars.generators.matrix-accounts = {
    files."registration-token" = {
      secret = true;
      restartUnits = restart;
    };
    files."lgo-password" = {
      secret = true;
      restartUnits = restart;
    };
    # Also read by the Hermes container (roles.hermes.agents.hermes.matrix.passwordGenerator).
    files."hermes-password" = {
      secret = true;
      restartUnits = restart ++ ["hermes-secrets.service" "container@hermes.service"];
    };
    runtimeInputs = [pkgs.openssl pkgs.coreutils];
    script = ''
      set -euo pipefail
      ${random "registration-token"}
      ${random "lgo-password"}
      ${random "hermes-password"}
    '';
  };

  # One generator per further agent account: a new file in `matrix-accounts` would re-run it
  # and rotate every password there. Also read by that agent's container.
  clan.core.vars.generators.matrix-hermes-sgo = {
    files."password" = {
      secret = true;
      restartUnits = restart ++ ["hermes-sgo-secrets.service" "container@hermes-sgo.service"];
    };
    runtimeInputs = [pkgs.openssl pkgs.coreutils];
    script = ''
      set -euo pipefail
      ${random "password"}
    '';
  };
  clan.core.vars.generators.matrix-hermes-go = {
    files."password" = {
      secret = true;
      restartUnits = restart ++ ["hermes-go-secrets.service" "container@hermes-go.service"];
    };
    runtimeInputs = [pkgs.openssl pkgs.coreutils];
    script = ''
      set -euo pipefail
      ${random "password"}
    '';
  };

  clanarchy.containers.matrix = {
    enable = true;
    mac = "02:00:00:90:00:1b";
    stateDirs = [
      {
        path = stateRoot;
        owner = uid;
        group = uid;
        mode = "0700";
      }
      {
        path = signalState;
        owner = signalUid;
        group = signalUid;
        mode = "0700";
      }
      {
        path = gmState;
        owner = gmUid;
        group = gmUid;
        mode = "0700";
      }
    ];
    secrets."matrix.env" = {
      REGISTRATION_TOKEN = {
        file = gen.files."registration-token".path;
        required = true;
      };
      LGO_PASSWORD = {
        file = gen.files."lgo-password".path;
        required = true;
      };
      HERMES_PASSWORD = {
        file = gen.files."hermes-password".path;
        required = true;
      };
      HERMES_SGO_PASSWORD = {
        file = config.clan.core.vars.generators.matrix-hermes-sgo.files."password".path;
        required = true;
      };
      HERMES_GO_PASSWORD = {
        file = config.clan.core.vars.generators.matrix-hermes-go.files."password".path;
        required = true;
      };
    };
    bindMounts."/var/lib/continuwuity" = {
      hostPath = stateRoot;
      isReadOnly = false;
    };
    bindMounts."/var/lib/mautrix-signal" = {
      hostPath = signalState;
      isReadOnly = false;
    };
    bindMounts."/var/lib/mautrix-gmessages" = {
      hostPath = gmState;
      isReadOnly = false;
    };
    allowFrom = [
      {
        peer = traefikAddr;
        inherit port;
      }
    ];

    config = {
      pkgs,
      lib,
      ...
    }: {
      time.timeZone = "Europe/Berlin";
      users.users.continuwuity.uid = uid;
      users.groups.continuwuity.gid = uid;
      users.users.mautrix-signal.uid = signalUid;
      users.groups.mautrix-signal.gid = signalUid;
      users.users.mautrix-gmessages = {
        isSystemUser = true;
        group = "mautrix-gmessages";
        uid = gmUid;
        home = "/var/lib/mautrix-gmessages";
      };
      users.groups.mautrix-gmessages.gid = gmUid;

      services.mautrix-signal = {
        enable = true;
        # goolm (pure Go) instead of libolm, which nixpkgs marks insecure.
        package = pkgs.mautrix-signal.override {withGoolm = true;};
        registerToSynapse = false;
        serviceDependencies = ["continuwuity.service"];
        settings = {
          homeserver = {
            address = "http://127.0.0.1:${toString port}";
            domain = serverName;
          };
          appservice = {
            address = "http://127.0.0.1:${toString signalPort}";
            hostname = "127.0.0.1";
            port = signalPort;
          };
          bridge = {
            # Household accounts may use it, lgo administers it; nobody relays through it.
            relay.enabled = false;
            permissions = {
              "*" = "block";
              ${serverName} = "user";
              "@lgo:${serverName}" = "admin";
            };
          };
          # Element X only creates encrypted DMs, and an unencrypting bridge refuses them. The bot
          # logs in as an appservice user and cross-signs its own device, so clients trust it.
          encryption = {
            allow = true;
            default = true;
            self_sign = true;
            pickle_key = "$ENCRYPTION_PICKLE_KEY";
          };
        };
        # Encrypts the bot's crypto store; losing it means a new bot device. Kept with the state.
        environmentFile = "/var/lib/mautrix-signal/pickle.env";
      };
      systemd.services.mautrix-signal-pickle = {
        description = "Create the mautrix-signal pickle key once";
        wantedBy = ["mautrix-signal.service"];
        before = ["mautrix-signal.service"];
        unitConfig.ConditionPathExists = "!/var/lib/mautrix-signal/pickle.env";
        serviceConfig.Type = "oneshot";
        script = ''
          umask 077
          printf 'ENCRYPTION_PICKLE_KEY=%s\n' "$(${pkgs.openssl}/bin/openssl rand -hex 32)" \
            > /var/lib/mautrix-signal/pickle.env
          chown mautrix-signal:mautrix-signal /var/lib/mautrix-signal/pickle.env
        '';
      };

      # ── Google Messages (SMS/RCS) ──────────────────────────────────────────
      #
      # Same shape as services.mautrix-signal: the settings go through the store WITHOUT
      # secrets, envsubst fills the pickle key from the state dir, and the registration's
      # tokens are copied into the config on every start. The registration is generated once.
      # Register it once, as @lgo in #admins:
      #   !admin appservices register
      #   ```yaml
      #   <contents of /srv/state/matrix-gmessages/registration.yaml>
      #   ```
      # then DM @gmessagesbot:matrix.goclan.org, send `login`, and scan the QR code with
      # Google Messages → Device pairing on the phone.
      systemd.services.mautrix-gmessages-pickle = {
        description = "Create the mautrix-gmessages pickle key once";
        wantedBy = ["mautrix-gmessages.service"];
        before = ["mautrix-gmessages.service"];
        unitConfig.ConditionPathExists = "!/var/lib/mautrix-gmessages/pickle.env";
        serviceConfig.Type = "oneshot";
        script = ''
          umask 077
          printf 'ENCRYPTION_PICKLE_KEY=%s\n' "$(${pkgs.openssl}/bin/openssl rand -hex 32)" \
            > /var/lib/mautrix-gmessages/pickle.env
          chown mautrix-gmessages:mautrix-gmessages /var/lib/mautrix-gmessages/pickle.env
        '';
      };
      systemd.services.mautrix-gmessages = let
        dir = "/var/lib/mautrix-gmessages";
        package = pkgs.mautrix-gmessages.override {withGoolm = true;};
        settings = (pkgs.formats.json {}).generate "mautrix-gmessages-config.json" {
          homeserver = {
            address = "http://127.0.0.1:${toString port}";
            domain = serverName;
          };
          appservice = {
            address = "http://127.0.0.1:${toString gmPort}";
            hostname = "127.0.0.1";
            port = gmPort;
            id = "gmessages";
            bot = {
              username = "gmessagesbot";
              displayname = "SMS Bridge Bot";
            };
            username_template = "gmessages_{{.}}";
            as_token = "";
            hs_token = "";
          };
          database = {
            type = "sqlite3-fk-wal";
            uri = "file:${dir}/mautrix-gmessages.db?_txlock=immediate";
          };
          bridge = {
            command_prefix = "!gm";
            # Same rule as the Signal bridge: household may use it, lgo administers it.
            relay.enabled = false;
            permissions = {
              "*" = "block";
              ${serverName} = "user";
              "@lgo:${serverName}" = "admin";
            };
          };
          # Element X only creates encrypted DMs; see the Signal bridge above.
          encryption = {
            allow = true;
            default = true;
            self_sign = true;
            pickle_key = "$ENCRYPTION_PICKLE_KEY";
          };
          # `generate` would be rewritten on every start; nothing uses these.
          provisioning.shared_secret = "disable";
          public_media.signing_key = "";
          direct_media.server_key = "";
          double_puppet = {
            servers = {};
            secrets = {};
          };
          logging = {
            min_level = "info";
            writers = [
              {
                type = "stdout";
                format = "pretty-colored";
                time_format = " ";
              }
            ];
          };
        };
      in {
        description = "mautrix-gmessages, a Matrix bridge for Google Messages (SMS/RCS)";
        wantedBy = ["multi-user.target"];
        wants = ["network-online.target" "continuwuity.service"];
        after = ["network-online.target" "continuwuity.service"];
        path = [pkgs.ffmpeg-headless];
        restartTriggers = [settings];
        preStart = ''
          umask 0177
          ${pkgs.envsubst}/bin/envsubst -o ${dir}/config.yaml -i ${settings}
          if [ ! -f ${dir}/registration.yaml ]; then
            ${package}/bin/mautrix-gmessages --generate-registration \
              --config=${dir}/config.yaml --registration=${dir}/registration.yaml
          fi
          ${pkgs.yq}/bin/yq -s '.[0].appservice.as_token = .[1].as_token
            | .[0].appservice.hs_token = .[1].hs_token | .[0]' \
            ${dir}/config.yaml ${dir}/registration.yaml > ${dir}/config.yaml.tmp
          mv ${dir}/config.yaml.tmp ${dir}/config.yaml
        '';
        serviceConfig = {
          User = "mautrix-gmessages";
          Group = "mautrix-gmessages";
          EnvironmentFile = "${dir}/pickle.env";
          WorkingDirectory = dir;
          ExecStart = "${package}/bin/mautrix-gmessages --config=${dir}/config.yaml --registration=${dir}/registration.yaml";
          Restart = "on-failure";
          RestartSec = "30s";
          LockPersonality = true;
          NoNewPrivileges = true;
          PrivateDevices = true;
          PrivateTmp = true;
          ProtectClock = true;
          ProtectControlGroups = true;
          ProtectHome = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectSystem = "strict";
          ReadWritePaths = [dir];
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          SystemCallArchitectures = "native";
          SystemCallFilter = ["@system-service"];
          UMask = "0027";
        };
      };

      services.matrix-continuwuity = {
        enable = true;
        settings.global = {
          server_name = serverName;
          address = ["0.0.0.0"];
          port = [port];
          allow_federation = true;
          # Keys are fetched from each server directly, so no notary learns who we talk to.
          trusted_servers = [];
          # Federation on :443 through Traefik's `wan` entrypoint; no :8448.
          well_known.server = "${serverName}:443";
          # Nothing about our users to strangers: no profile lookups from other servers, no
          # unauthenticated profile reads, no device names, no public room directory.
          allow_inbound_profile_lookup_federation_requests = false;
          require_auth_for_profile_requests = true;
          allow_device_name_federation = false;
          allow_public_room_directory_over_federation = false;
          allow_announcements_check = false;
          allow_registration = true;
          registration_token_file = "/run/continuwuity/registration-token";
          # Element X refuses a server without /.well-known/matrix/client.
          well_known.client = "https://${serverName}";
          # Password login only. With OAuth ("hybrid", the default) Element X and Fractal log in via
          # OAuth, and resetting cross-signing then wants a browser step (auth/m.oauth/fallback/web)
          # this server does not implement: 404, and no client could verify (2026-12-11).
          oauth.compatibility_mode = "disabled";
          # Element Call's SFU (containers/rtc.nix), advertised to clients as a MatrixRTC transport.
          matrix_rtc.foci = [
            {
              type = "livekit";
              livekit_service_url = "https://rtc.goclan.org";
            }
          ];
        };
      };
      systemd.services.continuwuity = {
        # DynamicUser with a bind-mounted state directory fails 238/STATE_DIRECTORY.
        serviceConfig.DynamicUser = lib.mkForce false;
        # The token file, readable by the service user only.
        serviceConfig.ExecStartPre = [
          "+${pkgs.writeShellScript "continuwuity-token" ''
            set -eu
            . ${secretsDir}/matrix.env
            install -d -m 0750 -o continuwuity -g continuwuity /run/continuwuity
            printf '%s' "$REGISTRATION_TOKEN" > /run/continuwuity/registration-token
            chown continuwuity:continuwuity /run/continuwuity/registration-token
            chmod 0400 /run/continuwuity/registration-token
          ''}"
        ];
      };

      # Idempotent: an existing account answers M_USER_IN_USE and is left alone. A fresh
      # server accepts only a one-time token it prints in its log until the first account
      # exists; that one is read from the journal of the running invocation.
      systemd.services.matrix-accounts = {
        description = "Create the Matrix accounts @lgo, @hermes, @hermes-sgo and @hermes-go";
        wantedBy = ["multi-user.target"];
        after = ["continuwuity.service"];
        requires = ["continuwuity.service"];
        path = [pkgs.curl pkgs.jq pkgs.gnused pkgs.gnugrep pkgs.systemd];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          EnvironmentFile = "${secretsDir}/matrix.env";
        };
        script = ''
          set -eu
          base=http://127.0.0.1:${toString port}
          for _ in $(seq 60); do curl -sf -o /dev/null $base/_matrix/client/versions && break; sleep 1; done
          id=$(systemctl show -p InvocationID --value continuwuity)
          # The banner with that token is logged a moment after the API answers: wait for it
          # while @lgo does not exist yet.
          first=""
          for _ in $(seq 60); do
            curl -s "$base/_matrix/client/v3/register/available?username=lgo" | grep -q M_USER_IN_USE && break
            first=$(journalctl -o cat _SYSTEMD_INVOCATION_ID="$id" | sed 's/\x1b\[[0-9;]*m//g' \
              | grep -o 'using the registration token [A-Za-z0-9]*' | tail -n1 | sed 's/.* //' || true)
            [ -n "$first" ] && break
            sleep 1
          done
          ${registerFn}
          register lgo "$LGO_PASSWORD" "$first" "$REGISTRATION_TOKEN"
          register hermes "$HERMES_PASSWORD" "$REGISTRATION_TOKEN"
          register hermes-sgo "$HERMES_SGO_PASSWORD" "$REGISTRATION_TOKEN"
          register hermes-go "$HERMES_GO_PASSWORD" "$REGISTRATION_TOKEN"
        '';
      };
    };
  };
}
