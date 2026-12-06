# A signed binary cache on ernst (Harmonia), and the substituter for it.
#
# The remote builder already sends compiles to ernst, but every path then
# reaches a client through a build dispatched over ssh-ng, one derivation at
# a time, through ernst's 8 build slots — even when ernst has had the output
# for days. A substituter fetches it over HTTP in parallel instead, before
# any build is scheduled. Above all, it is what makes a prebuild on ernst
# (all five toplevels from the weekly update) pay off on every laptop.
#
# Served on ernst's ZeroTier address ONLY, to the fleet's own ZeroTier
# addresses ONLY (same per-source ACL shape as @clanarchy/monitoring's scrape
# ACL). Harmonia serves any path in the store to whoever can reach it; the
# overlay is the trust boundary, the LAN is not.
#
# ORDERING: the public key is read from the repo at eval time. Until
# `clan vars generate ernst` has run, clients evaluate without the
# substituter and warn, rather than failing every machine's evaluation.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.nixCache;
  dir = config.clan.core.settings.directory;
  ztIpOf = m: lib.trim (builtins.readFile (dir + "/vars/shared/zerotier-ip-${m}-zerotier/ip/value"));

  pubKeyPath = dir + "/vars/per-machine/${cfg.serverMachine}/nix-cache-signing/key.pub/value";
  pubKey =
    if builtins.pathExists pubKeyPath
    then lib.trim (builtins.readFile pubKeyPath)
    else null;

  serverAddr = ztIpOf cfg.serverMachine;
in {
  options.clanarchy.nixCache = {
    server.enable = lib.mkEnableOption "serving this machine's Nix store as a signed binary cache (Harmonia) on its ZeroTier address";
    client.enable = lib.mkEnableOption "the fleet's own binary cache (Harmonia on {option}`clanarchy.nixCache.serverMachine`) as a substituter";

    serverMachine = lib.mkOption {
      type = lib.types.str;
      default = "ernst";
      description = "The clan machine that runs the cache. Its ZeroTier address and public key are read from its vars.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 5000;
      description = "TCP port Harmonia listens on.";
    };

    clients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = ["miralda" "jens" "biene" "birte"];
      description = ''
        Machines allowed to fetch, by their ZeroTier address. The server's
        firewall admits exactly these sources on {option}`port`.
      '';
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.server.enable {
      clan.core.vars.generators.nix-cache-signing = {
        files.key = {
          secret = true;
          owner = "root";
          group = "root";
          mode = "0400";
        };
        files."key.pub".secret = false;
        runtimeInputs = [pkgs.nix];
        # The key name is what clients see in narinfo `Sig:` lines and in
        # trusted-public-keys; renaming it invalidates every client's trust.
        script = ''
          nix-store --generate-binary-cache-key ${cfg.serverMachine}-cache-1 \
            "$out/key" "$out/key.pub"
        '';
      };

      services.harmonia.cache = {
        enable = true;
        signKeyPaths = [config.clan.core.vars.generators.nix-cache-signing.files.key.path];
        # cache.nixos.org advertises 40: for a path both have, the public
        # cache wins and ernst only serves what is fleet-specific.
        settings.priority = 50;
        settings.bind = "[${serverAddr}]:${toString cfg.port}";
      };
      # The socket starts at sockets.target, before ZeroTier has brought up
      # its interface and address; without FreeBind the bind fails at boot
      # with EADDRNOTAVAIL and the cache stays down until restarted by hand.
      systemd.sockets.harmonia.socketConfig.FreeBind = true;

      # Appended to nixos-fw before its catch-all refuse; the chain is
      # rebuilt on every start/reload, so no stop commands are needed.
      networking.firewall.extraCommands =
        lib.concatMapStrings (m: ''
          ip6tables -A nixos-fw -p tcp -s ${ztIpOf m}/128 -d ${serverAddr}/128 --dport ${toString cfg.port} -j nixos-fw-accept
        '')
        cfg.clients;
    })

    (lib.mkIf (cfg.client.enable && pubKey == null) {
      warnings = [
        ''
          clanarchy.nixCache: no public key at
          vars/per-machine/${cfg.serverMachine}/nix-cache-signing/key.pub — the
          fleet cache is not used. Run `clan vars generate ${cfg.serverMachine}`.
        ''
      ];
    })

    (lib.mkIf (cfg.client.enable && pubKey != null) {
      # extra-*: appended to cache.nixos.org, never replacing it.
      nix.settings.extra-substituters = ["http://[${serverAddr}]:${toString cfg.port}"];
      nix.settings.extra-trusted-public-keys = [pubKey];
      # With ernst off or the overlay down, a substituter that cannot be
      # reached must cost seconds, not the kernel's TCP SYN timeout per
      # path; nix then disables it for the rest of the run. `fallback`
      # builds locally (or remotely) when a fetch fails part-way.
      nix.settings.connect-timeout = lib.mkDefault 5;
      nix.settings.fallback = true;
    })
  ];
}
