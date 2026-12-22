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
  convertible = (config.clanarchy.hardware ? convertible) && config.clanarchy.hardware.convertible.enable;
  desktopUsers = lib.attrNames (lib.filterAttrs (_: u: u.isNormalUser) config.users.users);
  remoteDesktop = pkgs.callPackage ./umbriel/portal-uinput.nix {
    inherit (config.clanarchy.locale) keyboard;
  };
in {
  imports = [./desktop-common.nix];

  options.clanarchy.desktop.umbriel = {
    enable = lib.mkEnableOption "the Umbriel Wayland compositor with the Noctalia shell";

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
      lib.mkEnableOption "fingerprint authentication via fprintd (login, greeter, sudo, lock screen)";

    virtualCamera.enable =
      lib.mkEnableOption "the v4l2loopback virtual camera behind OBS's \"Start Virtual Camera\""
      // {default = true;};

    remoteInput.enable =
      lib.mkEnableOption ''
        a RemoteDesktop portal backend on /dev/uinput, so Valent's (KDE
        Connect's) "Remote input" from a phone works. Umbriel's own portal has
        no RemoteDesktop; see modules/desktop/umbriel/portal-uinput.py''
      // {default = true;};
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
    # A convertible, or anyone here on the mouse flavour: every user (the
    # rule from when the flavour was a machine setting).
    users.groups.input.members =
      lib.mkIf (convertible
        || lib.any (u: (config.home-manager.users.${u}.clanarchy.umbriel.flavour or "keyboard") == "mouse") desktopUsers)
      desktopUsers;

    # V4L2 loopback — the virtual camera behind OBS's "Start Virtual Camera".
    # exclusive_caps=1 makes apps (Meet, Zoom, …) enumerate it as a capture
    # device; video_nr=10 keeps it clear of physical cameras at /dev/video0….
    boot.extraModulePackages = lib.mkIf cfg.virtualCamera.enable [config.boot.kernelPackages.v4l2loopback];
    boot.kernelModules = lib.mkIf cfg.virtualCamera.enable ["v4l2loopback"];
    boot.extraModprobeConfig = lib.mkIf cfg.virtualCamera.enable (lib.mkAfter ''
      options v4l2loopback devices=1 video_nr=10 card_label="OBS Virtual Camera" exclusive_caps=1
    '');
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
