# Umbriel — the Noctalia project's wlroots/SceneFX compositor (scrolling,
# stacking, dwindle and master layouts per workspace; HDR, VRR, tearing;
# built-in Xwayland; its own screencast portal).
#
# A TRIAL, on jens only, as an extra greeter session beside niri (and labwc):
# the question is whether one compositor can replace both the scrolling niri
# and the floating labwc. See docs/guides/compositor-trial.md for the
# measurement procedure and what is being compared.
#
# ── NO UWSM HERE, ON PURPOSE ─────────────────────────────────────────────────
#
# niri and labwc are started through UWSM. Umbriel is not, because its own
# launcher already does everything UWSM does for us — read from the package,
# 0-unstable-2026-11-18 (`bin/start-umbriel`, `lib/systemd/user/*`):
#
#   - imports the login environment into the systemd user manager and D-Bus;
#   - runs the compositor as `umbriel.service` (Type=notify, session.slice);
#   - `umbriel-session.target` binds graphical-session.target and pulls
#     xdg-desktop-autostart.target, so every graphical-session.target unit
#     (Valent, Nextcloud, swayidle, the Noctalia plugin-source unit) starts
#     as it does under niri;
#   - on exit it starts `umbriel-shutdown.target`, which conflicts with
#     graphical-session.target and so stops the session cleanly.
#
# Wrapping that in `uwsm start` would manage the session twice. What UWSM
# gave us besides — `uwsm app --` putting each launched app in its own scope —
# is `systemd-run --user --scope` in umbriel-hm.nix's binds.
#
# The session entry is the package's own `Umbriel` (DesktopNames=Umbriel, so
# XDG_CURRENT_DESKTOP=Umbriel), registered by nixpkgs' programs.umbriel.
{
  config,
  lib,
  ...
}: let
  cfg = config.clanarchy.desktop.umbriel;
in {
  imports = [./desktop-common.nix];

  options.clanarchy.desktop.umbriel = {
    enable = lib.mkEnableOption "the Umbriel Wayland compositor with Noctalia (trial session)";

    display.scale = lib.mkOption {
      type = lib.types.float;
      default = 1.25;
      description = "Output scale factor for the primary display (eDP-1).";
    };

    input.pointerSpeed = lib.mkOption {
      type = lib.types.float;
      default = 0.0;
      description = "Touchpad and mouse sensitivity, -1.0 to 1.0 (libinput's acceleration speed). 0.0 is libinput's neutral baseline — the same default as niri's.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Package, session entry, user units, effects, and the portal
    # (xdg-desktop-portal-umbriel ships `umbriel-portals.conf`:
    # default=umbriel;gtk — ScreenCast, Screenshot, GlobalShortcuts and
    # InputCapture from umbriel, the rest from gtk). That file is
    # desktop-specific, so it does not touch the niri/labwc portal choice.
    programs.umbriel.enable = true;

    # Noctalia lock screen: its PamContext needs a dedicated PAM service.
    # Fingerprint as on niri (niri.nix sets fprintAuth on the same service
    # when both are enabled; the definitions agree).
    security.pam.services.noctalia.fprintAuth =
      lib.mkIf config.services.fprintd.enable true;

    home-manager.sharedModules = [./umbriel-hm.nix];
  };
}
