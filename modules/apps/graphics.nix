{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.apps.graphics;
in {
  options.clanarchy.apps.graphics = {
    simple.enable = lib.mkEnableOption "image editing (GIMP, Inkscape, image viewer)";
    power.enable = lib.mkEnableOption "professional graphics tools (darktable, Krita, color calibration)";
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.simple.enable {
      environment.systemPackages = with pkgs; [
        gimp
        inkscape
        loupe
      ];
      # Loupe opens pictures. Without a default, whichever app last claimed
      # image/* wins; on biene (2026-11-29) that was the Noctalia Annotator,
      # an editor. System-wide (/etc/xdg/mimeapps.list): a user's own
      # mimeapps.list still overrides it per type.
      xdg.mime.defaultApplications = lib.genAttrs [
        "image/png"
        "image/jpeg"
        "image/gif"
        "image/webp"
        "image/bmp"
        "image/tiff"
        "image/svg+xml"
        "image/heic"
        "image/heif"
        "image/avif"
        "image/jxl"
        "image/x-icon"
      ] (_: "org.gnome.Loupe.desktop");
    })

    (lib.mkIf cfg.power.enable {
      services.colord.enable = true;

      environment.systemPackages = with pkgs; [
        darktable
        krita
        argyllcms
        displaycal
      ];
    })
  ];
}
