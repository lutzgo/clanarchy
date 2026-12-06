{
  lib,
  pkgs,
  ...
}: {
  networking.hostName = "biene";
  networking.hostId = "cd9ef50b";

  # ZFS root, with the impermanence rollback that goes with it.  Stated rather
  # than derived: modules/rootfs.nix used to compute this from
  # `clanarchy.channel`, which meant a machine could not be moved to unstable
  # without silently changing filesystem.  The kernel problem that justified
  # the coupling is now solved directly there, by pinning
  # `zfs.latestCompatibleLinuxPackages`.
  clanarchy.rootfs = "zfs";
  # DNS: no global `networking.search` — search + routing attach to the
  # "home" NM profile.  See modules/networking/{resolved,skynet-dns-nm}.nix.

  # No targetHost set — clan auto-discovers biene via ZeroTier (same as miralda).
  # For initial deploy or when ZeroTier is unreachable, use:
  #   clan machines update biene --target-host root@biene.local
  time.timeZone = "Europe/Berlin";

  # Locale: German everywhere (CLI + desktop UI).
  # de layout for the greeter; us is added as a secondary layout by the compositor.
  clanarchy.locale = {
    language = "de_DE";
    keyboard.layout = "de";
  };

  # See miralda: pkgsForSystem's config doesn't propagate to nixosConfigurations,
  # which is what clan machines update uses.
  nixpkgs.config.allowUnfree = true;

  # machine-type (laptop, no Framework hw) and desktop (Umbriel, mouse flavour)
  # are assigned via inventory.instances in clan.nix.
  # Home wifi is provisioned via the clan wifi service (clan.nix).
  # Fritz!Box is biene-specific — managed via the bespoke modules/wifi.nix.
  clanarchy.hardware.cpu = "intel";

  # GTK ≥ 4.16 draws with Vulkan by default. On this Gemini Lake iGPU (i915,
  # glk) that hangs: measured 2026-11-29 after the jump to 26.11 (GTK 4.24),
  # regreet sat in drm_syncobj_array_wait_timeout the moment the password
  # field should appear — screen frozen, cursor still moving. The GL renderer
  # works (tested live). sessionVariables covers the GTK4 apps in the
  # logged-in session (Nautilus, Loupe, …). The greeter is noctalia-greeter
  # now, which is not GTK — regreet's wrapper with the same variable went
  # with it (2026-12).
  environment.sessionVariables.GSK_RENDERER = "ngl";
  clanarchy.users.admin.enable = true;
  clanarchy.users.sabine.enable = true;

  # The desktop: Umbriel (modules/desktop/umbriel.nix) — mouse-driven, because
  # sabine is (modules/users/sabine.nix). 1366×768 panel at native scale:
  # 1.25 would shrink the usable space to 1093×614.
  clanarchy.desktop.umbriel = {
    enable = true;
    display.scale = 1.0;
  };
  clanarchy.desktop.greeter.enable = true;
  # No clanarchy.desktop.gamescope: no gaming on this machine.

  # Hand big compiles to ernst.  biene had no builder at all until now, and
  # the cost showed: deploying it from a 2026-06 nixpkgs meant compiling
  # inkscape, quickshell and the icon themes locally, for hours, while a
  # 32-core machine sat idle one overlay away.
  clanarchy.remoteBuilder.client.enable = true;
  # Fetch what ernst already has instead of dispatching a build for it.
  clanarchy.nixCache.client.enable = true;
  clanarchy.apps.valent.enable = true;

  # Fritz!Box 7590 MX — biene-specific second wifi network.
  # Run `clan vars generate biene --generator wifi-fritzbox` to store the PSK.
  clanarchy.wifi.networks = [
    {
      ssid = "Fritz!Box 7590 MX";
      varName = "wifi-fritzbox";
    }
  ];

  # Syncthing — run as sabine so it can write to /home/sabine/Public.
  services.syncthing.user = "sabine";

  # iPhone support (photo backup via Nautilus, music sync via iTunes-in-Wine).
  # usbmuxd speaks the Apple mobile device protocol over USB; libimobiledevice
  # + ifuse plug into GVfs so Nautilus can browse the iPhone directly for
  # photos without needing iTunes. iTunes (installed via Lutris in sabine's
  # home.packages) is only needed for music sync back to the device.
  services.usbmuxd.enable = true;

  # Lid close → shut down (Sabine's preference), overriding the laptop-role
  # default of suspend on lid close. Hybrid-sleep is already unavailable here —
  # this machine is ZFS (`clanarchy.rootfs` above) — so this is a
  # preference about suspend, not about hibernation. Docked behaviour
  # (HandleLidSwitchDocked) keeps the systemd default: ignore.
  services.logind.settings.Login.HandleLidSwitch = lib.mkForce "poweroff";
  services.logind.settings.Login.HandleLidSwitchExternalPower = lib.mkForce "poweroff";

  # Swap partition is retained for memory pressure only. resumeDevice stays
  # set, but it is INERT: hibernation is refused on a ZFS root
  # (modules/roles/laptop.nix), and this machine is ZFS. Re-enabling
  # hibernation here is a reinstall on btrfs, not a one-line change — which
  # is why that claim is gone.
  boot.resumeDevice = "/dev/disk/by-partlabel/disk-main-swap";

  # Removable-media filesystem compatibility (USB sticks, SD cards, externals
  # handed over from Windows / Android / older Macs). Adds native kernel
  # drivers; userspace tools are added to systemPackages below.
  boot.supportedFilesystems = ["ntfs" "exfat" "vfat" "f2fs" "hfsplus"];

  # Force udisks2 (and every other mount consumer) to route NTFS through
  # ntfs-3g FUSE instead of the in-kernel ntfs3 driver. ntfs3 refuses to
  # mount volumes with a dirty $LogFile (common after Windows fast-startup
  # or an unclean unplug) and udisks2 has no fallback, so Nautilus just
  # errors out. ntfs-3g replays the journal automatically. Trade-off: FUSE
  # is slower than the kernel driver on large sequential I/O — unnoticeable
  # for removable media, worth the graceful recovery.
  services.udev.extraRules = ''
    SUBSYSTEM=="block", ENV{ID_FS_TYPE}=="ntfs", ENV{ID_FS_TYPE}="ntfs-3g"
  '';

  # App categories — package lists and services live in modules/apps/*.nix.
  clanarchy.apps.graphics.simple.enable = true;
  clanarchy.apps.media.enable = true;
  clanarchy.apps.gnomeCoreApps.enable = true;
  clanarchy.apps.desktopTools.enable = true;
  clanarchy.apps.flatpak.enable = true;

  # Supersonic, for Navidrome.  No package override: the fleet is on one
  # channel now, and there `supersonic` IS the Wayland build — upstream folded
  # Wayland support into the main package and dropped the separate
  # `supersonic-wayland` attribute, which would fail to evaluate here.
  clanarchy.apps.subsonic.enable = true;

  # GUI applications available to all biene users (file manager, doc viewer).
  # gvfs provides virtual filesystem support for nautilus
  # (network shares, MTP devices, trash, etc.).
  # loupe (image viewer) comes from clanarchy.apps.graphics.simple.
  environment.systemPackages = with pkgs; [
    nautilus
    evince
    # Removable-media filesystem tools (mkfs.*, fsck.*, repair helpers).
    ntfs3g
    exfatprogs
    dosfstools
    mtools
    f2fs-tools
    hfsprogs
    # iOS device access (paired with services.usbmuxd above). ifuse mounts the
    # iPhone as a FUSE filesystem; libimobiledevice provides idevice* CLIs +
    # the GVfs AFC backend Nautilus uses.
    libimobiledevice
    ifuse
    # PTP/camera fallback for iPhones that won't grant Trust (stuck in the
    # PTP-only USB configuration): gvfs-gphoto2 exposes the Camera Roll to
    # Nautilus like a regular digital camera, no Trust dialog required.
    gphoto2
  ];

  # libgphoto2's udev rules tag Apple/PTP devices with uaccess so the active
  # logind session user (sabine) gets device access without root or plugdev.
  services.udev.packages = [pkgs.libgphoto2];
  services.gvfs.enable = true;

  system.stateVersion = "25.11";
}
