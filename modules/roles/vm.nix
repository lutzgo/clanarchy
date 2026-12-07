{
  config,
  lib,
  pkgs,
  ...
}: {
  options.clanarchy.roles.vm = {
    enable = lib.mkEnableOption "VM role (QEMU/KVM guest, server defaults + optional desktop)";
  };

  config = lib.mkIf config.clanarchy.roles.vm.enable {
    # sshd (keys only, root by key) comes from modules/base.nix.

    clanarchy.nix.keepSince = "30d"; # store GC: modules/nix-maintenance.nix

    # QEMU guest tools
    services.qemuGuest.enable = true;
    services.spice-vdagentd.enable = true;
  };
}
