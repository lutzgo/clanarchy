# Umbriel — the Noctalia project's wlroots/SceneFX compositor, and the
# fleet's only compositor since 2026-12 (it replaced niri and labwc; the
# trial that decided it is in docs/architecture/decisions.md).
#
# ONE COMPOSITOR, THREE FLAVOURS. Umbriel picks a layout per workspace
# (scrolling, stacking, dwindle, master), so "how this machine is driven" is
# a setting, not a second compositor:
#
#   keyboard   miralda, jens — niri's way: scrolling columns, H/L/J/K, no dock;
#              a lone window takes the full width (umbriel-autotile).
#   mouse      biene (and sgo's laptop) — labwc's way: floating windows that
#              open maximized, title bars, a dock that shows on an empty
#              workspace; workspace 9 tiles adaptively (umbriel-autotile).
#   touch      birte's Desktop Mode, ernst's TV desktop — every window
#              full-screen, dock and bar on an empty workspace, edge swipes.
#
# The per-flavour config is modules/desktop/umbriel-hm.nix; the helpers that
# stand in for features Umbriel does not have yet are modules/desktop/umbriel/
# and docs/guides/umbriel-wishlist.md.
#
# ── NO UWSM, ON PURPOSE ──────────────────────────────────────────────────────
#
# Umbriel's own launcher already does what UWSM did for niri and labwc — read
# from the package, 0-unstable-2026-11-18 (`bin/start-umbriel`,
# `lib/systemd/user/*`):
#
#   - imports the login environment into the systemd user manager and D-Bus;
#   - runs the compositor as `umbriel.service` (Type=notify, session.slice);
#   - `umbriel-session.target` binds graphical-session.target and pulls
#     xdg-desktop-autostart.target, so every graphical-session.target unit
#     (Valent, Nextcloud, swayidle) starts with the session;
#   - on exit it starts `umbriel-shutdown.target`, which conflicts with
#     graphical-session.target and so stops the session cleanly.
#
# What UWSM gave besides — `uwsm app --` putting each launched app in its own
# scope — is `systemd-run --user --scope` in umbriel-hm.nix's binds.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.desktop.umbriel;
  desktopUsers = lib.attrNames (lib.filterAttrs (_: u: u.isNormalUser) config.users.users);
  gestureUsers =
    cfg.flavour
    != "keyboard"
    || ((config.clanarchy.hardware ? convertible) && config.clanarchy.hardware.convertible.enable);
  remoteDesktop = pkgs.callPackage ./umbriel/portal-uinput.nix {
    inherit (config.clanarchy.locale) keyboard;
  };
in {
  imports = [./desktop-common.nix];

  options.clanarchy.desktop.umbriel = {
    enable = lib.mkEnableOption "the Umbriel Wayland compositor with the Noctalia shell";

    flavour = lib.mkOption {
      type = lib.types.enum ["keyboard" "mouse" "touch"];
      default = "keyboard";
      description = ''
        How the desktop is driven. `keyboard`: scrolling columns and niri's
        binds, no dock. `mouse`: floating windows that open maximized, title
        bars, a dock on an empty workspace, workspace 9 tiling adaptively.
        `touch`: every window full-screen, dock and bar on an empty workspace,
        touchscreen edge swipes. See the header of modules/desktop/umbriel.nix.
      '';
    };

    display.scale = lib.mkOption {
      type = lib.types.float;
      default = 1.25;
      description = "Output scale factor for the primary display (eDP-1).";
    };

    outputs = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
      default = {};
      example = {"HDMI-A-1".scale = 2.0;};
      description = ''
        Extra `[output.<name>]` tables for Umbriel's config, beside the eDP-1
        one built from `display.scale`. Names as `umbriel outputs` prints them.
      '';
    };

    input.pointerSpeed = lib.mkOption {
      type = lib.types.float;
      # 0.4, as the niri and labwc roles had — the feel every machine has.
      default = 0.4;
      description = "Touchpad and mouse sensitivity, -1.0 to 1.0 (libinput's acceleration speed). 0.0 is libinput's neutral baseline.";
    };

    fprintd.enable =
      lib.mkEnableOption "fingerprint authentication via fprintd (login, greeter, sudo, lock screen)"
      // {default = cfg.flavour == "keyboard";};

    keepassxc.enable =
      lib.mkEnableOption "KeePassXC, started minimized with the session"
      // {default = cfg.flavour == "keyboard";};

    nextcloud.enable =
      lib.mkEnableOption "the Nextcloud desktop sync client, started with the session"
      // {default = cfg.flavour == "keyboard";};

    lgoLook = lib.mkEnableOption ''
      lgo's look: the base09 accent in Noctalia's Stylix palette and ghostty
      beside foot. Set by modules/desktop/look-lgo.nix, on the machines whose
      screens he set up (miralda, jens, birte, ernst)'';

    autotile.enable =
      lib.mkEnableOption ''
        umbriel-autotile on every scrolling workspace: a lone window takes the
        full width, the second makes both half-width (modules/desktop/umbriel/
        assist.py). On for the keyboard flavour and the mouse flavour's
        workspace 9; the touch flavour is full width anyway''
      // {default = cfg.flavour != "touch";};

    remoteInput.enable =
      lib.mkEnableOption ''
        a RemoteDesktop portal backend on /dev/uinput, so Valent's (KDE
        Connect's) "Remote input" from a phone works. Umbriel's own portal has
        no RemoteDesktop; see modules/desktop/umbriel/portal-uinput.py''
      // {default = true;};

    # ── Look ────────────────────────────────────────────────────────────────
    # The subset of niri's look options that Umbriel can express, under the
    # same names; modules/desktop/look-lgo.nix sets lgo's values.
    gaps = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 16;
      description = "Gap between windows, and between windows and the screen edge, in logical pixels.";
    };

    cornerRadius = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 8;
      description = "Rounded-corner radius for windows, in logical pixels. 0 gives square corners.";
    };

    opacity = {
      focused = lib.mkOption {
        type = lib.types.float;
        default = 1.0;
        description = "Opacity of the focused window.";
      };
      unfocused = lib.mkOption {
        type = lib.types.float;
        default = 1.0;
        description = "Opacity of unfocused windows. The gap between this and `focused` is the inactive dim; equal values remove it.";
      };
      terminal = lib.mkOption {
        type = lib.types.float;
        default = 1.0;
        description = "Opacity of a focused foot terminal, overriding `focused` for it alone.";
      };
      opaqueApps = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          "^chromium-browser$"
          "^org\\.chromium\\.Chromium$"
          "^chromium$"
          "^google-chrome$"
          "^microsoft-edge$"
          "^org\\.gimp\\.GIMP$"
          "^gimp$"
          "^libreoffice"
          "^soffice$"
          "^org\\.darktable\\.darktable$"
          "^darktable$"
          "^krita$"
          "^com\\.obsproject\\.Studio$"
          "^com\\.github\\.xournalpp\\.xournalpp$"
          "^org\\.inkscape\\.Inkscape$"
        ];
        description = "app-id regexes held at full opacity while focused — apps that draw their own canvas and become unreadable when translucent. Check an app's id with `umbriel windows`. Setting this replaces the list; use `extraOpaqueApps` to add to it.";
      };
      extraOpaqueApps = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["^Element$"];
        description = "app-id regexes appended to `opaqueApps`.";
      };
    };

    blur = {
      passes = lib.mkOption {
        type = lib.types.ints.between 1 10;
        default = 3;
        description = "Number of blur passes behind translucent windows and Noctalia surfaces.";
      };
      noise = lib.mkOption {
        type = lib.types.float;
        default = 0.02;
        description = "Film grain mixed into the blurred backdrop, 0.0 to 1.0.";
      };
      saturation = lib.mkOption {
        type = lib.types.float;
        default = 1.5;
        description = "Saturation of the blurred backdrop; above 1.0 compensates for the wash-out of averaging.";
      };
    };

    shadow = {
      enable = lib.mkEnableOption "drop shadows behind windows";
      softness = lib.mkOption {
        type = lib.types.ints.unsigned;
        default = 30;
        description = "Blur radius of the shadow, in logical pixels.";
      };
      color = lib.mkOption {
        type = lib.types.str;
        default = "#00000070";
        description = "Shadow colour as #RRGGBBAA; the alpha is its strength.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # Package, session entry (umbriel.desktop), user units, effects, and the
    # portal (xdg-desktop-portal-umbriel: ScreenCast, Screenshot,
    # GlobalShortcuts, InputCapture).
    programs.umbriel.enable = true;

    # The secrets store: Nextcloud's and Chromium's passwords, the Secret
    # portal below, and the keyring the one-passphrase boot unlocks
    # (single-password-boot.nix asserts its PAM step). nixpkgs' programs.niri
    # turned it on by itself; programs.umbriel does not.
    services.gnome.gnome-keyring.enable = lib.mkDefault true;

    # Umbriel's portal file leaves gaps: no Secret (Flatpak apps' passwords),
    # no Background (apps asking to run in the background), no RemoteDesktop.
    # This file in /etc/xdg wins over the package's copy, so it restates the
    # package's lines and adds Secret to gnome-keyring, Background to the
    # GNOME backend and RemoteDesktop to our uinput backend.
    xdg.portal = {
      enable = true;
      extraPortals =
        [pkgs.xdg-desktop-portal-gtk pkgs.xdg-desktop-portal-gnome]
        ++ lib.optional cfg.remoteInput.enable remoteDesktop;
      config.umbriel =
        {
          default = ["umbriel" "gtk"];
          # Luciole's chooser when installed, gtk's otherwise (package line).
          "org.freedesktop.impl.portal.FileChooser" = ["luciole" "gtk"];
          "org.freedesktop.impl.portal.Background" = ["gnome"];
          "org.freedesktop.impl.portal.Access" = ["gtk"];
          "org.freedesktop.impl.portal.Notification" = ["gtk"];
        }
        // lib.optionalAttrs config.services.gnome.gnome-keyring.enable {
          "org.freedesktop.impl.portal.Secret" = ["gnome-keyring"];
        }
        // lib.optionalAttrs cfg.remoteInput.enable {
          "org.freedesktop.impl.portal.RemoteDesktop" = ["uinput"];
        };
      # A client without XDG_CURRENT_DESKTOP (rare: a unit started before the
      # session imported its environment) still gets a working portal.
      config.common.default = lib.mkDefault "gtk";
    };

    # The uinput backend writes to /dev/uinput. hardware.uinput makes the
    # node group-writable for `uinput`; every normal user on a desktop machine
    # is added below (whoever can log in can already type).
    hardware.uinput.enable = lib.mkIf cfg.remoteInput.enable true;
    users.groups.uinput.members = lib.mkIf cfg.remoteInput.enable desktopUsers;

    # The gesture helpers (lisgd on a touchscreen, libinput-gestures on the
    # mouse flavour's touchpad) read /dev/input directly, which takes the
    # `input` group. Same trade as uinput above: a user who can log in at
    # this seat already has the keyboard in front of them.
    users.groups.input.members = lib.mkIf gestureUsers desktopUsers;

    # V4L2 loopback — the virtual camera behind OBS's "Start Virtual Camera".
    # exclusive_caps=1 makes apps (Meet, Zoom, …) enumerate it as a capture
    # device; video_nr=10 keeps it clear of physical cameras at /dev/video0….
    boot.extraModulePackages = [config.boot.kernelPackages.v4l2loopback];
    boot.kernelModules = ["v4l2loopback"];
    boot.extraModprobeConfig = lib.mkAfter ''
      options v4l2loopback devices=1 video_nr=10 card_label="OBS Virtual Camera" exclusive_caps=1
    '';
    environment.systemPackages = [pkgs.v4l-utils];

    # Fingerprint. Per-service sub-attributes, so each service's other
    # options merge normally.
    services.fprintd.enable = lib.mkDefault cfg.fprintd.enable;
    security.pam.services.login.fprintAuth = lib.mkIf cfg.fprintd.enable true;
    security.pam.services.greetd.fprintAuth = lib.mkIf cfg.fprintd.enable true;
    security.pam.services.sudo.fprintAuth = lib.mkIf cfg.fprintd.enable true;
    # Noctalia's lock screen: its PamContext needs a dedicated PAM service,
    # with or without a fingerprint reader.
    security.pam.services.noctalia = lib.optionalAttrs cfg.fprintd.enable {fprintAuth = true;};

    home-manager.sharedModules = [./umbriel-hm.nix];
  };
}
