{lib, ...}: {
  networking.hostName = "miralda";
  # No networking.hostId: that is a ZFS requirement (it keys pool ownership).

  # btrfs on LVM on LUKS, with the impermanence rollback that goes with it.
  # See machines/miralda/disko.nix. boot.resumeDevice is set by disko, to the
  # swap LV inside the LUKS container.
  clanarchy.rootfs = "btrfs";

  # Umbriel, rose-pine, apps, tablet, Syncthing: modules/profiles/lgo-workstation.nix.
  clanarchy.profiles.lgoWorkstation = {
    enable = true;
    blacklistWacom = true; # no built-in digitizer here
  };

  clanarchy.hardware.cpu = "amd";

  # Darktable exports in ~/Pictures/immich-inbox go to Immich on ernst
  # (modules/immich-upload.nix). Its `immich-api-key` prompt needs Immich's
  # accounts first; turn on with `clan vars generate miralda --generator
  # immich-api-key`, then deploy, at a TTY, never answered blank.
  clanarchy.immich.upload.enable = true;

  # ESP by disk id: model+serial survives reinstalls, unlike the PARTUUID
  # (re-minted by every mkfs) and the partlabel (`disk-main-ESP` on every
  # machine and installer stick, see modules/disko/btrfs.nix).
  fileSystems."/boot".device =
    lib.mkForce "/dev/disk/by-id/nvme-WD_BLACK_SN850X_1000GB_23141B801914-part1";

  system.stateVersion = "25.11";
}
