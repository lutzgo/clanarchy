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
    # Server defaults (headless baseline)
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        PermitRootLogin = "prohibit-password";
      };
    };

    clanarchy.nix.keepSince = "30d"; # store GC: modules/nix-maintenance.nix

    # QEMU guest tools
    services.qemuGuest.enable = true;
    services.spice-vdagentd.enable = true;
  };
}
