# Ovumcy, Sarinah's cycle tracker, at cycle.goclan.org. Health data: Authelia admits only her
# (personalHosts in ingress-policy.nix), and no agent or tool reads it. Behind Authelia she has
# her own Ovumcy account; registration stays open because nobody else can reach the page.
{
  config,
  pkgs,
  lib,
  ...
}: let
  traefikAddr = "10.0.90.12";
  port = 8080;
  uid = 3048;
  stateRoot = "/srv/state/ovumcy";
  secretsDir = "/run/ovumcy-secrets";
  ovumcy = pkgs.callPackage ./pkgs/ovumcy.nix {};
  keyGen = config.clan.core.vars.generators.ovumcy-secret-key;
in {
  # Generated once; rotating it ends every session and invalidates TOTP secrets.
  clan.core.vars.generators.ovumcy-secret-key = {
    files."key" = {
      secret = true;
      restartUnits = ["ovumcy-secrets.service" "container@ovumcy.service"];
    };
    runtimeInputs = [pkgs.openssl pkgs.coreutils];
    script = ''
      set -euo pipefail
      openssl rand -hex 32 | tr -d '\n' > "$out/key"
    '';
  };

  clanarchy.containers.ovumcy = {
    enable = true;
    mac = "02:00:00:90:00:1d";
    stateDirs = [
      {
        path = stateRoot;
        owner = uid;
        group = uid;
        mode = "0700";
      }
    ];
    secrets."ovumcy.env".SECRET_KEY = {
      file = keyGen.files."key".path;
      required = true;
    };
    bindMounts."/var/lib/ovumcy" = {
      hostPath = stateRoot;
      isReadOnly = false;
    };
    allowFrom = [
      {
        peer = traefikAddr;
        inherit port;
      }
    ];

    config = {...}: {
      time.timeZone = "Europe/Berlin";
      users.users.ovumcy = {
        isSystemUser = true;
        group = "ovumcy";
        inherit uid;
      };
      users.groups.ovumcy.gid = uid;

      systemd.services.ovumcy = {
        description = "Ovumcy cycle tracker";
        wantedBy = ["multi-user.target"];
        after = ["network.target"];
        environment = {
          PORT = toString port;
          DB_DRIVER = "sqlite";
          DB_PATH = "/var/lib/ovumcy/data/ovumcy.db";
          # The restore fence: a restored database must not revive revoked feeds or sessions.
          CALENDAR_FEED_FENCE_PATH = "/var/lib/ovumcy/fence/calendar-feed.fence";
          DEFAULT_LANGUAGE = "de";
          REGISTRATION_MODE = "open";
          TZ = "Europe/Berlin";
          COOKIE_SECURE = "true";
          TRUST_PROXY_ENABLED = "true";
          PROXY_HEADER = "X-Real-Ip";
          TRUSTED_PROXIES = traefikAddr;
        };
        serviceConfig = {
          ExecStartPre = [
            "+${pkgs.writeShellScript "ovumcy-dirs" ''
              set -eu
              install -d -m 0700 -o ovumcy -g ovumcy /var/lib/ovumcy/data /var/lib/ovumcy/fence
            ''}"
          ];
          ExecStart = lib.getExe ovumcy;
          EnvironmentFile = "${secretsDir}/ovumcy.env";
          User = "ovumcy";
          Group = "ovumcy";
          WorkingDirectory = "/var/lib/ovumcy";
          Restart = "on-failure";
          RestartSec = "10s";
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ReadWritePaths = ["/var/lib/ovumcy"];
          CapabilityBoundingSet = [""];
          RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
          LockPersonality = true;
          MemoryDenyWriteExecute = true;
          SystemCallArchitectures = "native";
        };
      };
    };
  };
}
