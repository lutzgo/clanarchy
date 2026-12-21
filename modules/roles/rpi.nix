{
  config,
  lib,
  ...
}: {
  options.clanarchy.roles.rpi = {
    enable = lib.mkEnableOption "Raspberry Pi role (headless, no desktop by default)";
  };

  config = lib.mkIf config.clanarchy.roles.rpi.enable {
    # RPi SoC firmware — non-free blobs required for VideoCore GPU and WiFi chip
    hardware.enableRedistributableFirmware = true;

    # The boot loader is per machine. gerald (Pi 5) uses nixos-raspberrypi's
    # "kernel" bootloader: machines/gerald/configuration.nix. No EFI, so no
    # systemd-boot.
  };
}
