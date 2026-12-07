{
  config,
  lib,
  ...
}: {
  options.clanarchy.roles.server = {
    enable = lib.mkEnableOption "server role (headless, SSH, no GUI)";
  };

  config = lib.mkIf config.clanarchy.roles.server.enable {
    # sshd (keys only, root by key) comes from modules/base.nix.

    clanarchy.nix.keepSince = "30d"; # store GC: modules/nix-maintenance.nix

    # ── Headless hardening ────────────────────────────────────────────────

    # sudo and nix-daemon limits: modules/base.nix (every machine).

    # NixOS injects a default package set (perl, rsync, strace, …) into
    # every system's PATH via environment.defaultPackages.  On a headless
    # server we want an empty baseline and to opt in explicitly per module
    # (e.g. pciutils / smartmontools in configuration.nix).  mkForce so
    # this beats the nixpkgs default without needing higher priority than
    # any downstream additions (those still layer in via systemPackages).
    environment.defaultPackages = lib.mkForce [];
  };
}
