# Firefly III: the household ledger at finance.goclan.org. Authelia (2FA, lgo and sgo) in front; Firefly's
# remote-user login trusts `X-Firefly-User`, which Traefik sets to one constant after Authelia,
# so everyone allowed in shares one Firefly account (Firefly keeps data per user).
# The container firewall admits only Traefik, so no one else can present that header.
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
  stateRoot = "/srv/state/firefly";
  secretsDir = "/run/firefly-secrets";
  keyGen = config.clan.core.vars.generators.firefly-app-key;
in {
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
    ];
    secrets."firefly.env".APP_KEY = {
      file = keyGen.files."app-key".path;
      required = true;
    };
    bindMounts."/var/lib/firefly-iii" = {
      hostPath = stateRoot;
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

    config = {lib, ...}: {
      time.timeZone = "Europe/Berlin";
      # Firefly formats amounts with setlocale(de_DE); without it every page warns.
      i18n.supportedLocales = ["en_US.UTF-8/UTF-8" "de_DE.UTF-8/UTF-8"];
      users.users.firefly-iii.uid = uid;
      users.groups.firefly-iii.gid = uid;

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
