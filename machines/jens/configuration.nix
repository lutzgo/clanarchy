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

  # One passphrase at boot: the LUKS passphrase systemd-cryptsetup already
  # cached is reused to unlock gnome-keyring after autologin. Possible here
  # only because this machine is LUKS — see the module header and
  # machines/jens/disko.nix.
  #
  # Your user password MUST equal the LUKS passphrase. Nothing checks it; a
  # mismatch means login succeeds and the keyring quietly stays locked.
  clanarchy.singlePasswordBoot = {
    enable = true;
    user = "lgo";
    # The .desktop Exec line, not the session name — see the option docs.
    # Umbriel since 2026-12-02 (compositor trial): its own start-umbriel,
    # no UWSM (modules/desktop/umbriel.nix). Was
    # `uwsm start -F -- /run/current-system/sw/bin/niri-session`.
    command = "${config.programs.umbriel.package}/bin/start-umbriel";
  };

  # DNS: no global `networking.search` — see modules/networking/resolved.nix
  # for the rationale.  The skynet.lan search suffix + Technitium routing
  # attach to the "home" wifi NM profile in modules/networking/skynet-dns-nm.nix.
  time.timeZone = "Europe/Berlin";

  # Locale: English US everywhere (CLI + Noctalia GUI) — same as miralda.
  # compose:ralt → Right Alt becomes Compose key for German Umlauts:
  #   Compose " a → ä   Compose " o → ö   Compose " u → ü   Compose s s → ß
  clanarchy.locale = {
    language = "en_US";
    keyboard.layout = "us";
    keyboard.options = "compose:ralt";
  };

  # machine-type and desktop roles are assigned via inventory.instances in clan.nix.
  # Home wifi is provisioned via the clan wifi service (inventory.instances.wifi).
  # EDUDUS (university WPA2-Enterprise) is jens-specific — managed via the
  # bespoke modules/wifi.nix, same pattern as biene's Fritz!Box network.
  # Declarative NM profile lives in /run (regenerated every boot), so unlike a
  # GUI-added connection it isn't lost to the ZFS rollback of /etc on reboot.
  # Run `clan vars generate jens --generator wifi-edudus` to store identity
  # + password. No CA certificate is configured (matches "no CA certificate
  # required" on the phone this already works on) — add one here if EDUDUS
  # publishes a RADIUS server cert and stricter validation is wanted.
  clanarchy.wifi.networks = [
    {
      ssid = "EDUDUS";
      varName = "wifi-edudus";
      auth = "peap";
    }
  ];
  #
  # Framework Laptop 12 is Intel (Raptor Lake U) where miralda is AMD.  That
  # single line does more than microcode: modules/roles/laptop.nix reads it to
  # pick the GPU baseline (intel-media-driver rather than amdgpu + Rusticl) and
  # to enable thermald, which is Intel-only.
  clanarchy.hardware.cpu = "intel";

  # 1920×1200 on a 12.2" panel is ~186 PPI — close enough to miralda's 201 that
  # it wants the same treatment: 80×25 boot menu and a ter-v24n console font.
  clanarchy.display.scale = 1.25;

  # Stylix palette + polarity — see modules/themes/palettes.nix for the
  # registry. Stated explicitly rather than left to the option default so the
  # two Niri workstations declare their palettes the same way.
  clanarchy.theme = "rose-pine";

  # lgo's niri look (modules/desktop/niri-look.nix, shared with miralda,
  # birte and ernst's TV desktop). Gaps are this machine's own: smaller, for
  # the 12" panel.
  imports = [
    ../../modules/desktop/niri-look.nix

    # COMPOSITOR TRIAL (2026-12): labwc and Umbriel as extra greeter sessions
    # beside niri, to measure all three on the same hardware and decide
    # whether Umbriel can replace both niri and labwc. niri stays the
    # inventory role; the autologin starts Umbriel (singlePasswordBoot
    # above). Procedure and results:
    # docs/guides/compositor-trial.md. Remove these two imports and the
    # block below to end the trial.
    ../../modules/desktop/labwc.nix
    ../../modules/desktop/umbriel.nix
    ../../modules/desktop/compositor-bench.nix
    # Plasma Bigscreen as a fifth session (TV shell, tested on the laptop).
    ../../modules/desktop/plasma-bigscreen-trial.nix
  ];
  clanarchy.desktop.niri.gaps = 10;

  clanarchy.desktop.labwc = {
    enable = true;
    display.scale = config.clanarchy.desktop.niri.display.scale;
    input.pointerSpeed = config.clanarchy.desktop.niri.input.pointerSpeed;
  };
  # GREETER TRIAL (2026-12): noctalia-greeter instead of regreet. lgo's
  # Noctalia syncs its appearance to it without a polkit prompt.
  clanarchy.desktop.greeter = "noctalia";
  services.displayManager.noctalia-greeter.passwordlessSyncUsers = ["lgo"];

  clanarchy.desktop.umbriel = {
    enable = true;
    display.scale = config.clanarchy.desktop.niri.display.scale;
    input.pointerSpeed = config.clanarchy.desktop.niri.input.pointerSpeed;
  };

  # 2-in-1: iio-niri auto-rotation, niri-tablet touchscreen gestures (a
  # patched niri, built from source) and the on-screen keyboard. See
  # modules/hardware/convertible.nix; the gesture block and the OSK binds
  # (Mod+O, swipe up from the bottom edge) are in modules/desktop/niri-hm.nix.
  clanarchy.hardware.convertible.enable = true;

  # ZSA Voyager: udev rules for Oryx / Keymapp, plus Keymapp itself.
  # Oryx's *browser* features (live training, web flashing) need WebHID, which
  # librewolf and firefox do not implement — use chromium for those, or
  # Keymapp, which needs no browser at all. See modules/hardware/zsa.nix.
  clanarchy.hardware.zsa = {
    enable = true;
    # Vial too — needs Vial firmware on the Voyager; see the option.
    vial.enable = true;
  };

  clanarchy.users.lgo.enable = true;
  clanarchy.users.admin.enable = true;

  # 26.05: pkgsForSystem's config only reaches clanInternals.machines.<sys>.<name>,
  # NOT nixosConfigurations.<name> (which clan machines update uses). So we still
  # have to set allowUnfree at the NixOS module level for the deploy path.
  nixpkgs.config.allowUnfree = true;

  # App categories — package lists and services live in modules/apps/*.nix.
  clanarchy.apps.graphics.simple.enable = true;
  clanarchy.apps.graphics.power.enable = true;
  clanarchy.apps.media.enable = true;
  clanarchy.apps.communication.enable = true;
  clanarchy.apps.containers.enable = true;
  clanarchy.apps.flatpak.enable = true;
  clanarchy.apps.desktopTools.enable = true;

  # M22 — the darktable end of the photo pipeline; see modules/immich-upload.nix.
  #
  # OFF DELIBERATELY, AND NOT A TODO.  Enabling it declares the
  # `immich-api-key` generator, whose prompt cannot be answered until Immich is
  # deployed and its accounts exist — and a pending prompt blocks the deploy of
  # EVERY machine in the flake, including the ernst deploy that would make the
  # key obtainable.  The deadlock and the two-step turn-on are in that module's
  # header and in SN5.  To turn it on, in this order and at a TTY:
  #
  #     clan vars generate jens --generator immich-api-key
  #     clan machines update jens
  clanarchy.immich.upload.enable = false;

  # Mount the ESP by DISK-ID — not by the partlabel disko assigns, and not by
  # PARTUUID.  modules/disko/base.nix owns the partlabel ambiguity
  # (`disk-main-ESP` on every machine in the fleet and on every installer
  # stick) and what it costs.
  #
  # THIS WAS A PARTUUID UNTIL 2026-09-22, AND THAT IS A TRAP ON REINSTALL.
  # PARTUUID is minted afresh by each `mkfs`, so the value went stale the
  # moment `clan machines install jens` re-ran disko and the machine came up
  # with a /boot device that does not exist — circularly, because the new value
  # can only be read off the installed machine and updating it needs a deploy
  # the machine must boot to accept.
  #
  # The disk-id path has neither problem: it names model+serial, so it can
  # never resolve to a USB stick, and the partition number is fixed by
  # modules/disko/base.nix (ESP is always partition 1).  Survives reinstalls
  # untouched.  Same device string as machines/jens/disko.nix, plus `-part1`.
  fileSystems."/boot".device =
    lib.mkForce "/dev/disk/by-id/nvme-WD_BLACK_SN770M_2TB_252738400046-part1";

  # ZFS pool alerts via ntfy.sh — URL prompted at `clan vars generate jens` time.
  # No clanarchy.zfs.ntfy: its zedlet is ZFS-event-specific (ZEVENT_POOL,
  # ZEVENT_VDEV_PATH). btrfs surfaces device trouble through the kernel log
  # and SMART instead; there is no equivalent hook to subscribe to here.

  # Hand big compiles to ernst — 32 cores and 249 GB, versus this machine's
  # 2P+8E cores.  More lopsided here than on miralda, so more worth having.
  clanarchy.remoteBuilder.client.enable = true;

  # OpenTabletDriver — Huion Kamvas Pro 24 (DP-5), same as miralda.  The
  # tablet lives on the desk rather than travelling, so this only does
  # anything when jens is docked there; the daemon is cheap when no tablet
  # is attached.
  hardware.opentabletdriver.enable = true;

  # The NixOS OTD module sets Restart=on-failure with no delay.  If the daemon
  # crashes at graphical-session.target activation time (before the session is
  # fully settled), the default burst limit (5 attempts in 10 s) is exhausted
  # immediately and the service stays dead.
  # Fix: restart regardless of exit code (daemon sometimes exits 0 on init
  # failure), 5 s between attempts, 10 attempts per 2-minute window.
  systemd.user.services.opentabletdriver = {
    serviceConfig = {
      Restart = lib.mkForce "always";
      # mkForce since 26.11: upstream now sets RestartSec = 3 itself.
      RestartSec = lib.mkForce "5s";
    };
    unitConfig = {
      StartLimitBurst = 10;
      StartLimitIntervalSec = 120;
    };
  };

  # hid_uclogic conflicts with OTD when the tablet is connected at boot.
  # boot.blacklistedKernelModules writes to /etc/modprobe.d (main system only);
  # extraModprobeConfig is also embedded in the initrd so the module is
  # suppressed before udev processes the USB device.
  #
  # DELIBERATELY NARROWER THAN MIRALDA, which also blacklists `wacom`.  That
  # is free on miralda, which has no built-in digitizer — but jens does, and
  # some convertible panels drive their active pen through exactly that
  # module.  Blacklisting it there risks trading a working stylus for a
  # conflict that only `hid_uclogic` actually causes.  If the Huion turns out
  # to misbehave on jens in a way `hid_uclogic` alone does not explain, check
  # `lsmod | grep wacom` with the pen working before adding it.
  boot.extraModprobeConfig = ''
    blacklist hid_uclogic
  '';

  # Syncthing — run as lgo so it can write to /home/lgo/Public.
  services.syncthing.user = "lgo";
  # Syncthing state survives ZFS rollback.
  environment.persistence."/persist".directories = ["/var/lib/syncthing"];

  system.stateVersion = "25.11";
}
