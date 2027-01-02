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

  # The panel's measured profile (BOE 0x0BCA), applied by Umbriel to the whole
  # screen: untagged sRGB is mapped into the panel's primaries, and the
  # profile's vcgt calibrates white and grey. Then darktable's display profile
  # stays sRGB, or it would correct twice. MEASURED 2027-01-02 with the i1Display
  # Pro HL at 40 % backlight (90 cd/m²), D65, gamma 2.2: profile error 0.19
  # ΔE2000 average, 0.92 max; panel covers 96 % of sRGB; through the mapping the
  # white reads 6528 K, 0.2 ΔE from daylight (bare panel: 6658 K, 1.0 ΔE).
  # Remeasure if the panel ages or the editing brightness changes:
  # docs/guides/darktable-workflow.md, "Display calibration".
  clanarchy.desktop.umbriel.outputs."eDP-1" = {
    color_profile = "${./eDP-1.icc}";
    sdr_gamut = "srgb";
  };

  # darktable's "Immich" export target; the key is the shared clan var
  # darktable-immich-key (modules/users/lgo.nix).
  clanarchy.users.lgo.darktableImmich.enable = true;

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
