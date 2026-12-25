# A login console on the KVM: the iGPU's head and the KVM's keyboard and
# mice become a second logind seat, seat1, and kmscon runs a login there.
#
# WHY A SECOND SEAT. The GL.iNet Comet KVM sits on the iGPU's HDMI (card2)
# and is the fallback way into this machine. Before this, it showed a black
# screen whenever the couch session ran, which is nearly always: Linux has
# ONE set of virtual terminals, the couch session holds tty1 in graphics
# mode, and that blanks console text on every head, not just the TV's. And
# a VT switch from the KVM would have switched the TV with it. A seat is
# logind's own unit of "screen plus input devices", independent of the
# VTs, so seat1 can show a terminal while seat0 shows Steam or Kodi.
#
# What else it buys:
#   - the KVM's keyboard and mice stop typing into Steam/Kodi: input on
#     seat1 is invisible to seat0's session;
#   - logind refuses TakeDevice on card2 from a seat0 session, so gamescope
#     can never be handed the KVM's card again (it was, 2026-12-23; the
#     direct fix is roles.htpc.display.gpuVkDevice).
#
# What it does NOT touch: firmware, the boot menu and the initrd (including
# the disk-unlock prompt) still show on the KVM. The initrd has its own udev
# rules, and the BIOS draws there before any of this exists.
#
# Security: this is a root-capable login prompt reachable by anyone who can
# open the KVM's web interface. They still need a password (root has one;
# users are immutable, so it is a clan var, not something typed here).
# Decided by the operator 2026-12-23 over a read-only status screen.
#
# Tested live on ernst 2026-12-23 (runtime udev rules + a transient unit):
# kmscon opened seat1 through logind and held only card2 and the three KVM
# input nodes. The active VT stayed tty1, and Kodi on the TV was untouched.
{
  config,
  lib,
  pkgs,
  ...
}: let
  # The iGPU (Granite Ridge, 1002:13c0) — boot_vga, drives the KVM's HDMI.
  kvmGpuPath = "pci-0000:7a:00.0";
  # GL.iNet Comet's USB HID ("Glinet Composite Device", serial CAFEBABE):
  # one keyboard and two mouse interfaces.
  kvmHid = {
    vendor = "38eb";
    product = "0002";
  };
  seat = "seat1";

  # 72: after systemd's 71-seat.rules (which tags DRM cards and input
  # devices "seat" and "master-of-seat"), before 73-seat-late.rules (which
  # reads ID_SEAT to build ID_FOR_SEAT and the uaccess grant). Too late and
  # logind has already seen the device on seat0 — the same trap the TV-card
  # rule in modules/roles/htpc.nix fell into.
  #
  # The input rule matches ATTRS (any parent), not ENV{ID_VENDOR_ID}: logind
  # seats input by the `inputN` node, which is the one 71-seat.rules tags,
  # and ID_VENDOR_ID is only set on its eventN children. Matching ENV put
  # the event nodes on seat1 and left the keyboard on seat0. MEASURED on
  # ernst 2026-12-23.
  seatRules = pkgs.writeTextFile {
    name = "clanarchy-kvm-seat-udev-rules";
    destination = "/lib/udev/rules.d/72-clanarchy-kvm-seat.rules";
    text = ''
      SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ENV{ID_PATH}=="${kvmGpuPath}", ENV{ID_SEAT}="${seat}"
      SUBSYSTEM=="input", ATTRS{idVendor}=="${kvmHid.vendor}", ATTRS{idProduct}=="${kvmHid.product}", ENV{ID_SEAT}="${seat}"
    '';
  };
in {
  services.udev.packages = [seatRules];

  # kmscon has no seat flag: it takes its devices from libseat, and libseat's
  # logind backend from the logind session it runs in. So the service opens
  # a PAM session (pam_systemd) and names the seat in XDG_SEAT, which is how
  # pam_systemd places a session on a seat without a VT. The same shape as
  # kmscon's own seatless kmscon.service, which nixpkgs' services.kmscon does
  # not offer: that one replaces the VT gettys of seat0, which here are not
  # ours to replace.
  security.pam.services.kmscon-seat1 = {
    useDefaultRules = false;
    rules = {
      auth.permit = {
        order = 10000;
        control = "required";
        modulePath = "${config.security.pam.package}/lib/security/pam_permit.so";
      };
      account.unix = {
        order = 10000;
        control = "required";
        modulePath = config.security.pam.pam_unixModulePath;
      };
      session = {
        unix = {
          order = 10000;
          control = "required";
          modulePath = config.security.pam.pam_unixModulePath;
        };
        systemd = {
          order = 10100;
          control = "required";
          modulePath = "${config.systemd.package}/lib/security/pam_systemd.so";
          # class greeter, not the service default: libseat's logind
          # backend needs a session that can become ACTIVE on its seat, and
          # a service's default class (background-light) never does.
          settings = {
            type = "tty";
            class = "greeter";
          };
        };
      };
    };
  };

  systemd.services.kmscon-seat1 = {
    description = "Login console on the KVM (${seat})";
    wantedBy = ["multi-user.target"];
    after = ["systemd-logind.service" "systemd-user-sessions.service" "plymouth-quit-wait.service"];
    wants = ["systemd-logind.service"];
    environment = {
      XDG_SEAT = seat;
      LIBSEAT_BACKEND = "logind";
    };
    serviceConfig = {
      User = "root";
      PAMName = "kmscon-seat1";
      # Take fbcon off the VTs first. fbcon draws on fb0, which IS this
      # card (the iGPU is boot_vga), and on every VT switch it forces its
      # own mode onto it, master or not (drm_fb_helper_set_par restores
      # with force). greetd and logind touch tty1 at every couch session
      # start, end and switch, so the first one after boot replaced
      # kmscon's framebuffer with fbcon's blank 1920x1080 one. kmscon never
      # recovers from that: it logged "atomic pageflip failed, -22" for
      # two days while the KVM stayed black (2026-12-23 14:38 →
      # 2026-12-25; it went wrong 80 s after the live test that passed).
      # Unbinding hands the VTs to the dummy console. fbcon was only ever on
      # this head; the TV runs gamescope/Kodi and never shows it. Boot and
      # the unlock prompt come before this unit, so they still show; a
      # kernel panic after boot will not show on the KVM.
      ExecStartPre = pkgs.writeShellScript "kvm-unbind-fbcon" ''
        for v in /sys/class/vtconsole/vtcon*; do
          case "$(cat "$v/name")" in
            *"frame buffer"*) echo 0 > "$v/bind" ;;
          esac
        done
      '';
      ExecStart = lib.concatStringsSep " " [
        (lib.getExe pkgs.kmscon)
        # EXPLICIT, although `--help` says "[on]": the code defaults it off
        # (config.c: CONF_OPTION_BOOL(0, "libseat", ..., false)). Without it
        # kmscon takes a real VT (it grabbed tty2) and waits, blank, for
        # that VT to become active, which on this machine it never does.
        "--libseat"
        "--no-switchvt"
        "--login"
        "--"
        config.services.getty.loginProgram
        "-p"
      ];
      Restart = "always";
      RestartSec = "2s";
    };
  };

  # kmscon's default font is "monospace"; make sure one exists.
  fonts.packages = [pkgs.hack-font];
}
