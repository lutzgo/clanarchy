{
  config,
  lib,
  pkgs,
  ...
}: {
  imports = [./desktop-common.nix];

  options.clanarchy.desktop.labwc = {
    enable = lib.mkEnableOption "labwc Wayland compositor with Noctalia";

    display.scale = lib.mkOption {
      type = lib.types.float;
      default = 1.25;
      description = "Output scale factor for the primary display (eDP-1).";
    };

    input.pointerSpeed = lib.mkOption {
      type = lib.types.float;
      default = 0.4;
      description = "Touchpad acceleration speed. Range: -1.0 (slowest) to 1.0 (fastest).";
    };

    keepassxc.enable = lib.mkEnableOption "autostart KeePassXC password manager";
    nextcloud.enable = lib.mkEnableOption "autostart Nextcloud desktop sync client";
    valent.enable = lib.mkEnableOption "Valent KDE Connect daemon (for Noctalia valent-connect plugin)";
  };

  config = lib.mkIf config.clanarchy.desktop.labwc.enable {
    # labwc compositor + Wayland utilities
    environment.systemPackages = with pkgs; [labwc wlopm swappy satty];

    # UWSM — creates a uwsm-labwc.desktop session file picked up by regreet.
    programs.uwsm.waylandCompositors.labwc = {
      prettyName = "labwc";
      comment = "labwc compositor managed by UWSM";
      binPath = "/run/current-system/sw/bin/labwc";
    };

    # XDG portal — wlr for screen capture, gtk for file chooser.
    # Per-desktop (labwc sets XDG_CURRENT_DESKTOP=labwc:wlroots, so
    # labwc-portals.conf applies) plus a `common` fallback one step weaker
    # than mkDefault: on a labwc-only machine (biene) it is the fallback as
    # before; where niri is the primary session too (jens), niri's wins.
    xdg.portal = {
      enable = true;
      extraPortals = [pkgs.xdg-desktop-portal-wlr pkgs.xdg-desktop-portal-gtk];
      config.labwc.default = ["wlr" "gtk"];
      config.common.default = lib.mkOverride 1100 ["wlr" "gtk"];
    };

    # Noctalia PAM service — required for the lock screen's PamContext authentication.
    # Without this, Noctalia falls back to the "login" PAM service.
    security.pam.services.noctalia = {};

    # Shared HM desktop module for all graphical users
    home-manager.sharedModules = [./labwc-hm.nix];

    # Valent for Noctalia's valent-connect plugin — see modules/apps/valent.nix.
    clanarchy.apps.valent.enable = lib.mkIf config.clanarchy.desktop.labwc.valent.enable true;
  };
}
