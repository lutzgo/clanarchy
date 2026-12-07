{
  clanLib,
  directory,
  lib,
  ...
}:
#
# @clanarchy/atuin — shell history synced across the fleet through a server
# on the ZeroTier overlay.
#
# Atuin encrypts every record on the client before it syncs, so the server
# only ever stores ciphertext. All clients of one instance share one
# encryption key (a shared clan var), so each machine needs one `atuin login`
# and no key transfer.
#
# server: atuin-server on its ZeroTier address only, SQLite state, reachable
#         only from the client machines' ZeroTier addresses.
# client: home-manager's programs.atuin for one user, synced to the server.
let
  ztIpOf = machine:
    clanLib.getPublicValue {
      generator = "zerotier-ip-${machine}-zerotier";
      file = "ip";
      flake = directory;
      default = null;
    };
in {
  _class = "clan.service";
  manifest.name = "@clanarchy/atuin";
  manifest.description = "Atuin shell-history sync server and clients over ZeroTier.";
  manifest.readme = builtins.readFile ./atuin.md;

  roles.server = {
    description = "atuin-server on this machine's ZeroTier address.";
    interface.options = {
      port = lib.mkOption {
        type = lib.types.port;
        default = 8888;
      };
      openRegistration = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Allow `atuin register`. On only while creating accounts.";
      };
    };

    perInstance = {
      settings,
      roles,
      ...
    }: {
      nixosModule = {
        config,
        pkgs,
        ...
      }: let
        self = ztIpOf config.networking.hostName;
        clients = lib.filter (ip: ip != null) (map ztIpOf (lib.attrNames (roles.client.machines or {})));
      in {
        assertions = [
          {
            assertion = self != null;
            message = "@clanarchy/atuin: no ZeroTier address for ${config.networking.hostName}; run `clan vars generate`.";
          }
        ];

        services.atuin = {
          enable = true;
          host = self;
          inherit (settings) port openRegistration;
          database.createLocally = false;
          database.uri = "sqlite:///var/lib/atuin/atuin.db";
        };
        # A static user, NOT the module's DynamicUser: on an impermanent
        # machine every deploy recreates /var/lib/private as 0755 (the parent
        # of a persist entry), and systemd then refuses every start
        # (status=238/STATE_DIRECTORY). That crash-looped this server from a
        # deploy on 2026-12-07 on. Same decision as roles.voice in local-ai.
        users.users.atuin = {
          isSystemUser = true;
          group = "atuin";
        };
        users.groups.atuin = {};
        systemd.services.atuin = {
          # The ZeroTier address appears some seconds after boot; a bind
          # before that fails, so retry rather than stay down.
          after = ["zerotierone.service"];
          wants = ["zerotierone.service"];
          serviceConfig = {
            DynamicUser = lib.mkForce false;
            User = "atuin";
            Group = "atuin";
            StateDirectory = "atuin";
            StateDirectoryMode = "0700";
            Restart = "on-failure";
            RestartSec = 5;
          };
        };
        environment.persistence."/persist".directories = [
          {
            directory = "/var/lib/atuin";
            user = "atuin";
            group = "atuin";
            mode = "0700";
          }
        ];

        # Appended to nixos-fw before its catch-all refuse, per client.
        networking.firewall.extraCommands =
          lib.concatMapStrings (ip: ''
            ip6tables -A nixos-fw -p tcp -s ${ip}/128 -d ${self}/128 --dport ${toString settings.port} -j nixos-fw-accept
          '')
          clients;
      };
    };
  };

  roles.client = {
    description = "Sync one user's shell history (home-manager programs.atuin).";
    interface.options.user = lib.mkOption {
      type = lib.types.str;
      default = "lgo";
    };

    perInstance = {
      instanceName,
      settings,
      roles,
      ...
    }: {
      nixosModule = {
        config,
        pkgs,
        ...
      }: let
        server = lib.head (lib.attrNames roles.server.machines);
        port = roles.server.machines.${server}.settings.port;
        serverIp = ztIpOf server;
        gen = "atuin-key-${instanceName}";
        keyPath = config.clan.core.vars.generators.${gen}.files.key.path;
      in {
        # One key for every client of this instance. Atuin's key file format:
        # base64 of a msgpack array of the 32 key bytes (`atuin key --base64`
        # round-trips it; checked with atuin 18.24).
        clan.core.vars.generators.${gen} = {
          share = true;
          files.key = {
            secret = true;
            owner = settings.user;
          };
          runtimeInputs = [pkgs.python3];
          script = ''
            python3 -I -c '
            import os, base64, sys
            b = bytearray(b"\xdc\x00\x20")
            for x in os.urandom(32):
                b += bytes([x]) if x < 128 else bytes([0xcc, x])
            sys.stdout.write(base64.b64encode(bytes(b)).decode())
            ' > "$out/key"
          '';
        };

        home-manager.users.${settings.user} = {config, ...}: let
          data = "${config.xdg.dataHome}/atuin"; # persisted (~/.local/share)
        in {
          programs.atuin = {
            enable = true;
            enableNushellIntegration = true;
            enableZshIntegration = true;
            enableBashIntegration = true;
            # Ctrl+R only; the up arrow keeps the shell's own history.
            flags = ["--disable-up-arrow"];
            settings =
              {
                auto_sync = true;
                sync_frequency = "5m";
                key_path = keyPath;
                db_path = "${data}/history.db";
                record_store_path = "${data}/records.db";
                session_path = "${data}/session";
              }
              // lib.optionalAttrs (serverIp != null) {
                sync_address = "http://[${serverIp}]:${toString port}";
              };
          };
        };
      };
    };
  };
}
