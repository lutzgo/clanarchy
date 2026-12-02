# modules/hardware/convertible.nix — touch-first hardware: 2-in-1s and handhelds.
#
# Declares `clanarchy.hardware.convertible.enable` and guards its whole body on
# it, so importing this fleet-wide is inert on the machines that don't fold.
# The name predates the handheld: birte (a Steam Deck) uses it too, for the
# gestures and the on-screen keyboard, with auto-rotation off.
#
# What a touch-first machine needs that a clamshell doesn't:
#
#   1. Auto-rotation (`autoRotate`).  iio-sensor-proxy turns the raw IIO
#      accelerometer into orientation events; umbriel-autorotate
#      (modules/desktop/umbriel-hm.nix) sets Umbriel's output transform from
#      them.  Only for machines WITH an accelerometer: jens has
#      cros-ec-accel; birte has a light sensor and nothing else.
#   2. Touchscreen gestures.  Umbriel has none of its own; umbriel-gestures
#      (lisgd, modules/desktop/umbriel-hm.nix) adds edge swipes on every
#      convertible and on the touch flavour.
#   3. An on-screen keyboard, since folding the panel back puts the physical
#      keyboard face-down against the desk.  wvkbd is a layer-shell OSK.
#      It follows tablet mode (below); Mod+O, the bar button and a 2-finger
#      swipe up from the bottom edge toggle it by hand.
#
# Until 2026-12 (niri) this module also built niri with the niri-tablet
# gesture patches and ran iio-niri.
#
# Tablet-mode itself needs nothing here: the EC reports SW_TABLET_MODE and
# libinput already disables the internal keyboard and touchpad when it is set.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.hardware.convertible;
in {
  options.clanarchy.hardware.convertible = {
    enable = lib.mkEnableOption "touch-first hardware support (2-in-1 or handheld): auto-rotation, touchscreen gestures, on-screen keyboard";

    autoRotate = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Rotate the compositor output to follow the accelerometer
          (umbriel-autorotate). Turn this off on hardware without an
          accelerometer (a Steam Deck has none), or to keep the sensor
          available to applications without anything acting on it
          automatically.
        '';
      };

      output = lib.mkOption {
        type = lib.types.str;
        default = "eDP-1";
        description = "Compositor output name to rotate. The built-in panel on every laptop in this clan.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # Accelerometer / ambient-light daemon. umbriel-autorotate reads
    # orientation from it; Noctalia and GTK apps can query it too.
    hardware.sensor.iio.enable = cfg.autoRotate.enable;

    # On-screen keyboard. wvkbd-mobintl is the international layout build;
    # the binds that toggle it live in modules/desktop/umbriel-hm.nix, guarded
    # on this same option.
    environment.systemPackages = [pkgs.wvkbd];

    # ── The OSK follows tablet mode ───────────────────────────────────────
    # Folding the keyboard away brings wvkbd up, unfolding takes it down.
    # Not tied to a focused text field: that needs an OSK that is an input
    # method, and on 2026-12-02 neither worked here — squeekboard does not
    # build with the current rustc (and is not cached), stevia ran under
    # Umbriel but never appeared. Mod+O stays a manual toggle.
    #
    # The switch is whichever input device reports SW_TABLET_MODE (bit 1 of
    # its `sw` capabilities; gpio-keys on the Framework 12), read by the
    # user via the `input` group. Plasma has its own OSK handling: skipped
    # there.
    home-manager.sharedModules = [
      ({pkgs, ...}: let
        sc = "${pkgs.systemd}/bin/systemctl --user";
        watch = pkgs.writeShellScript "tablet-mode-osk" ''
          dev=
          for d in /sys/class/input/event*; do
            read -r caps 2>/dev/null <"$d/device/capabilities/sw" || continue
            if (( 0x''${caps##* } & 2 )); then dev=/dev/input/''${d##*/}; break; fi
          done
          [ -n "$dev" ] || { echo "no SW_TABLET_MODE device" >&2; exit 0; }
          apply() { if [ "$1" = 1 ]; then ${sc} start osk-wvkbd.service; else ${sc} stop osk-wvkbd.service; fi; }
          # evtest --query exits 10 when the switch is set.
          ${pkgs.evtest}/bin/evtest --query "$dev" EV_SW SW_TABLET_MODE
          if [ $? = 10 ]; then apply 1; else apply 0; fi
          ${pkgs.coreutils}/bin/stdbuf -oL ${pkgs.libinput}/bin/libinput debug-events --device "$dev" |
            while IFS= read -r line; do
              case "$line" in
                *"switch tablet-mode state 1"*) apply 1 ;;
                *"switch tablet-mode state 0"*) apply 0 ;;
              esac
            done
        '';
        notKde = pkgs.writeShellScript "session-is-not-kde" ''
          case "$(${sc} show-environment | ${pkgs.gnused}/bin/sed -n 's/^XDG_CURRENT_DESKTOP=//p')" in
            *KDE*) exit 1 ;;
            *) exit 0 ;;
          esac
        '';
      in {
        systemd.user.services.tablet-mode-osk = {
          Unit = {
            Description = "Show the on-screen keyboard in tablet mode";
            PartOf = ["graphical-session.target"];
            After = ["graphical-session.target"];
          };
          Service = {
            ExecCondition = "${notKde}";
            ExecStart = "${watch}";
            ExecStopPost = "${sc} stop osk-wvkbd.service";
            Restart = "on-failure";
            RestartSec = 2;
          };
          Install.WantedBy = ["graphical-session.target"];
        };
        # -L/-H: height in landscape/portrait, as the Mod+O binds use.
        systemd.user.services.osk-wvkbd = {
          Unit = {
            Description = "wvkbd on-screen keyboard (tablet mode)";
            PartOf = ["graphical-session.target"];
          };
          Service.ExecStart = "${pkgs.wvkbd}/bin/wvkbd-mobintl -L 250 -H 500";
        };
      })
    ];
  };
}
