{
  config,
  lib,
  ...
}: {
  networking.hostName = "jens";
  # No networking.hostId: that is a ZFS requirement (it keys pool ownership
  # so two hosts cannot import the same pool). btrfs needs none.

  # btrfs under LUKS, with the impermanence rollback that goes with it.
  # See machines/jens/disko.nix for why LUKS rather than ZFS native
  # encryption — it is what makes one-passphrase boot possible at all.
  clanarchy.rootfs = "btrfs";

  # Hibernation target. Derived from the disko disk name rather than
  # hardcoded: birte hung its first boot in an untimeouted start job because
  # a hardcoded `disk-main-swap` did not exist on a disk named something else.
  boot.resumeDevice = "/dev/disk/by-partlabel/disk-${
    builtins.head (builtins.attrNames config.disko.devices.disk)
  }-swap";

  # Umbriel, rose-pine, apps, tablet, Syncthing: modules/profiles/lgo-workstation.nix.
  # wacom stays loaded: jens's own pen may be driven by it.
  clanarchy.profiles.lgoWorkstation.enable = true;

  # EDUDUS (university WPA2-Enterprise, PEAP) via modules/wifi.nix until the
  # clan wifi service supports EAP. Identity + password:
  # `clan vars generate jens --generator wifi-edudus`. No CA certificate.
  clanarchy.wifi.networks = [
    {
      ssid = "EDUDUS";
      varName = "wifi-edudus";
      auth = "peap";
    }
  ];

  # Framework Laptop 12, Intel: also picks the GPU baseline and thermald
  # (modules/roles/laptop.nix).
  clanarchy.hardware.cpu = "intel";

  # lgo's gaps on this machine: smaller, for the 12" panel.
  home-manager.users.lgo.clanarchy.umbriel.gaps = 10;

  # 2-in-1: auto-rotation, touchscreen edge swipes and the on-screen keyboard
  # (follows tablet mode; Mod+O, the bar button). See
  # modules/hardware/convertible.nix and modules/desktop/umbriel-hm.nix.
  clanarchy.hardware.convertible.enable = true;

  # darktable's "Immich" export target; the key is the shared clan var
  # darktable-immich-key (modules/users/lgo.nix).
  clanarchy.users.lgo.darktableImmich.enable = true;

  # Off deliberately: its `immich-api-key` prompt would block every deploy
  # until answered. Turn on with `clan vars generate jens --generator
  # immich-api-key`, then deploy, at a TTY (modules/immich-upload.nix).
  clanarchy.immich.upload.enable = false;

  # darktable rolls this laptop does NOT hold (clan.nix, syncthing-darktable):
  # everything before 2026. Rolls are named YYYYMMDD…, so a year prefix
  # covers them. To free space: add the pattern, deploy, THEN delete the local
  # copy. Deleting a roll that is not ignored deletes it on ernst and miralda.
  # To drop all patterns set `[]`: removing the option leaves them in place.
  services.syncthing.settings.folders.darktable.ignorePatterns = [
    "/2023*"
    "/2024*"
    "/2025*"
  ];

  # ESP by disk id: model+serial survives reinstalls, unlike the PARTUUID
  # (re-minted by every mkfs, which broke jens on 2026-09-22).
  fileSystems."/boot".device =
    lib.mkForce "/dev/disk/by-id/nvme-WD_BLACK_SN770M_2TB_252738400046-part1";

  system.stateVersion = "25.11";
}
