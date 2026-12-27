# Excaliself, self-hosted Excalidraw, at draw.goclan.org. Replaces Nextcloud Whiteboard.
#
# On the WAN with Karakeep's posture (appApiHosts in ingress-policy.nix): no forward-auth,
# because guest share links, the MCP endpoint and MCP's OAuth flow have no Authelia session.
# Passwords are off (SSO_ONLY), so the only way in is Authelia's OIDC with 2FA; an MCP token
# can only be made from inside such a session. Each Hermes reaches /api/mcp with its person's
# token (roles.hermes `drawings`, service-modules/local-ai/hermes.nix).
#
# The FIRST person to sign in becomes the instance admin: lgo signs in right after the deploy.
#
# State: the PostgreSQL database and nothing else (pasted images live in it too), so a
# directory on zdata/state like Miniflux, no new dataset.
{
  config,
  pkgs,
  lib,
  ...
}: let
  baseDomain = "goclan.org";
  hostName = "draw.${baseDomain}";
  traefikAddr = "10.0.90.12";
  port = 3000;
  uid = 3056;
  # ids.uids.postgres: upstream-static, must not move into the 3000 block.
  postgresUid = 71;
  stateRoot = "/srv/state/excaliself";
  secretsDir = "/run/excaliself-secrets";
  excaliself = pkgs.callPackage ./pkgs/excaliself.nix {};
  authGen = config.clan.core.vars.generators.excaliself-auth;
  oidcGen = config.clan.core.vars.generators.authelia-oidc-excaliself;
in {
  # Rotating it signs everyone out and voids every MCP token and OAuth grant.
  clan.core.vars.generators.excaliself-auth = {
    files."secret" = {
      secret = true;
      restartUnits = ["excaliself-secrets.service" "container@excaliself.service"];
    };
    runtimeInputs = [pkgs.openssl pkgs.coreutils];
    script = ''
      set -euo pipefail
      openssl rand -base64 48 | tr -d '\n' > "$out/secret"
    '';
  };

  clanarchy.containers.excaliself = {
    enable = true;
    mac = "02:00:00:90:00:22";
    stateDirs = [
      {
        path = stateRoot;
        owner = "root";
        group = "root";
        mode = "0755";
      }
      # The parent of the version directory, so a major bump lands beside the old one on zdata.
      {
        path = "${stateRoot}/postgresql";
        owner = postgresUid;
        group = postgresUid;
        mode = "0700";
      }
    ];
    secrets."excaliself.env" = {
      BETTER_AUTH_SECRET = {
        file = authGen.files."secret".path;
        required = true;
      };
      OIDC_CLIENT_ID.value = "excaliself";
      OIDC_CLIENT_SECRET.file = oidcGen.files."excaliself-client-secret".path;
    };
    bindMounts."/var/lib/postgresql" = {
      hostPath = "${stateRoot}/postgresql";
      isReadOnly = false;
    };
    # Every browser, every guest and every Hermes arrives through Traefik.
    allowFrom = [
      {
        peer = traefikAddr;
        inherit port;
      }
    ];

    config = {pkgs, ...}: {
      time.timeZone = "Europe/Berlin";
      users.users.excaliself = {
        isSystemUser = true;
        group = "excaliself";
        inherit uid;
      };
      users.groups.excaliself.gid = uid;

      # Peer authentication over the socket: the database has no password to stage.
      services.postgresql = {
        enable = true;
        package = pkgs.postgresql_17;
        ensureDatabases = ["excaliself"];
        ensureUsers = [
          {
            name = "excaliself";
            ensureDBOwnership = true;
          }
        ];
      };

      systemd.services.excaliself = {
        description = "Excaliself (self-hosted Excalidraw)";
        wantedBy = ["multi-user.target"];
        after = ["network-online.target" "postgresql.service"];
        requires = ["postgresql.service"];
        wants = ["network-online.target"];
        environment = {
          HOST = "0.0.0.0";
          PORT = toString port;
          # `host` in the query points node-postgres at the socket directory.
          DATABASE_URL = "postgresql://excaliself@localhost/excaliself?host=/run/postgresql";
          # Sign-in, live collaboration and uploads refuse any other origin; SSO and MCP's
          # OAuth come back here.
          BASE_URL = "https://${hostName}";
          OIDC_ISSUER = "https://auth.${baseDomain}";
          OIDC_NAME = "Authelia";
          # Only Authelia signs anyone in, and Authelia knows only the household; lgo's
          # address is gmail, everyone else's is ours.
          SSO_ALLOWED_DOMAINS = "${baseDomain},gmail.com";
          SSO_ONLY = "true";
          # No daily call home; new releases come through this repo's pin.
          UPDATE_CHECK = "false";
        };
        serviceConfig = {
          ExecStart = lib.getExe excaliself;
          EnvironmentFile = "${secretsDir}/excaliself.env";
          User = "excaliself";
          Group = "excaliself";
          Restart = "on-failure";
          RestartSec = "10s";
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          CapabilityBoundingSet = [""];
          RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
          LockPersonality = true;
          SystemCallArchitectures = "native";
          # No MemoryDenyWriteExecute: V8's JIT needs W+X pages.
        };
      };

      environment.systemPackages = [pkgs.curl];
      documentation.enable = false;
      documentation.nixos.enable = false;
    };
  };
}
