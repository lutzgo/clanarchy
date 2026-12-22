# gerald — CrowPi L (Elecrow, model "CrowPi L V1.0") with a Raspberry Pi 4 (BCM2711; measured
# 2026-12-21: V3D 4.2 in the old card's logs, a Pi 4-range MAC, and lgo checked the board):
# lgo's tinkering and teaching box. aarch64, the only one in the fleet.
#
# Hardware support is nixos-raspberrypi (flake.nix): vendor kernel, firmware,
# config.txt and the bootloader. ernst builds this machine's closure under
# QEMU emulation (modules/nix-remote-builder.nix), so the vendor kernel must
# come from that flake's cache — see boot.kernelPackages below.
#
# lgo's desktop as on miralda/jens, composed here rather than by
# `clanarchy.profiles.lgoWorkstation`: that profile also brings Steam
# (gamescope), the ZSA tools, OpenTabletDriver and fprintd, which are x86-only
# or have no hardware here.
{
  config,
  lib,
  nixos-raspberrypi,
  ...
}: {
  networking.hostName = "gerald";
  # Over modules/base.nix's x86_64 default. nixos-raspberrypi's own
  # `lib.nixosSystem` would set it; clan builds the system, so it is set here.
  nixpkgs.hostPlatform = "aarch64-linux";

  # btrfs under LUKS with the impermanence rollback, as on the laptops
  # (machines/jens/disko.nix says why LUKS). The Pi 4's Cortex-A72 lacks the
  # ARMv8 crypto extensions, so AES runs in software. Reasoned, not measured:
  # that is still faster than the SD card; `cryptsetup benchmark` on gerald
  # says. If it is not, Adiantum is the cipher for this CPU (a reinstall).
  clanarchy.rootfs = "btrfs";

  # ── Boot ────────────────────────────────────────────────────────────────
  # "kernel": nixos-raspberrypi's generational bootloader. Firmware, kernels,
  # initrds and config.txt all live on the FAT partition at /boot/firmware
  # (machines/gerald/disko.nix); nothing reads /boot.
  boot.loader.raspberry-pi.bootloader = "kernel";
  # No EFI on a Pi: modules/base.nix's systemd-boot is off here.
  boot.loader.systemd-boot.enable = false;
  boot.loader.efi.canTouchEfiVariables = false;

  # The vendor kernel from nixos-raspberrypi's OWN package set, which is what
  # its cachix holds. The module's default (`pkgs.linuxPackages_rpi4`, through
  # its overlay) is the same source built against OUR nixpkgs: a cache miss,
  # and hours of kernel build under emulation on ernst.
  #
  # That package set is older than ours, and our NixOS modules read two
  # attributes from the kernel that it does not carry: `buildDTBs` (the vendor
  # kernel builds its DTBs) and `target` (aarch64's `Image`, as its own
  # platform says). They go in as passthru, which is not part of the
  # derivation, so the kernel's drv hash — and the cache hit — is unchanged.
  # Drop the extend when nixos-raspberrypi's pin reaches 26.11.
  # Plymouth needs a DRM device in the initrd. nixos-raspberrypi only makes
  # vc4 (and i2c_brcmstb, its HDMI DDC) *available* there, so the display
  # came up in stage 2, after Plymouth had given up — the same reason the
  # x86 machines load i915/amdgpu early. Its consoleLogLevel 7 (mkDefault)
  # also overrode `quiet`; 4 is what the rest of the fleet runs.
  boot.initrd.kernelModules = ["vc4" "i2c_brcmstb"];
  # …and it was still text-only: Plymouth uses text displays everywhere when
  # an active console is serial (nixos-raspberrypi adds console=serial0),
  # unless told to ignore those. plymouth.debug showed it never probed DRM.
  boot.kernelParams = ["plymouth.ignore-serial-consoles"];
  boot.consoleLogLevel = 4;

  boot.kernelPackages = nixos-raspberrypi.packages.aarch64-linux.linuxPackages_rpi4.extend (_: super: {
    kernel = super.kernel.overrideAttrs (old: {
      passthru =
        (old.passthru or {})
        // {
          target = "Image";
          buildDTBs = true;
        };
    });
  });

  # SD card first (2026-12); a USB stick is the planned upgrade if it is too
  # slow. Neither needs anything the Pi module does not already put in the
  # initrd (usb_storage; the SD controller is built in).

  # ── Desktop: lgo's, as on the laptops ───────────────────────────────────
  clanarchy.users.lgo.enable = true;

  # One passphrase at boot: the LUKS prompt (CrowPi keyboard, USB) unlocks
  # gnome-keyring after autologin. lgo's password MUST equal it.
  clanarchy.singlePasswordBoot = {
    enable = true;
    user = "lgo";
    noRtc = true; # a Pi 4 has no clock battery; see the option
  };

  # Grayscale antialiasing, not the fleet's RGB subpixel: at a fractional
  # scale on this 11.6" 1080p panel (driver board EDID claims 60 cm, so its
  # subpixel order is unknown), subpixel AA gives colour fringes and soft
  # edges. lgo, 2026-12-22: "make the text more crispy"; the scale stays.
  fonts.fontconfig.subpixel.rgba = lib.mkForce "none";

  clanarchy.locale = {
    language = "en_US";
    keyboard.layout = "us";
    keyboard.options = "compose:ralt";
  };

  clanarchy.theme = "rose-pine";
  clanarchy.wallpapers.hokusai.users = ["lgo"];
  clanarchy.wallpapers.nixAnarchy.default = "ws2";

  # The CrowPi L's 11.6" 1920×1080 panel is wired to the Pi's HDMI, so it is
  # HDMI-A-1, not eDP-1. PREDICTION, unmeasured: the name as `umbriel outputs`
  # prints it on first boot; if it differs, the panel runs at scale 1.0.
  clanarchy.display.scale = 1.25;
  clanarchy.desktop.umbriel = {
    enable = true;
    outputs."HDMI-A-1".scale = 1.25;
    # Off: any extra kernel module makes our nixpkgs' module aggregator copy
    # `modules.cer`, which the vendor kernel (built by the flake's older pin)
    # does not ship — the build fails. Back on with the 26.11 pin.
    virtualCamera.enable = false;
  };
  clanarchy.desktop.greeter.enable = true;
  # No clanarchy.desktop.gamescope: Steam is x86_64 only.

  clanarchy.apps = {
    graphics.simple.enable = true;
    media.enable = true;
    desktopTools.enable = true;
  };

  # Off for the same reason as on jens: its prompt would block every deploy.
  clanarchy.immich.upload.enable = false;

  clanarchy.hardware.cpu = "arm"; # no x86 microcode

  # What the laptop role gives miralda/jens, which this machine does not take
  # (its role is rpi): unfree (claude-code, …), builds on gerald itself sent
  # to ernst, and ernst's Harmonia cache.
  nixpkgs.config.allowUnfree = true;
  clanarchy.remoteBuilder.client.enable = true;
  clanarchy.nixCache.client.enable = true;

  system.stateVersion = "26.11";
}
