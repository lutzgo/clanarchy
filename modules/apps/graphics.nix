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

      # darktable's GPU path on AMD is Rusticl: mesa's OpenCL driver is a
      # separate output, and gpu.nix only sets RUSTICL_ENABLE. darktable 5.6
      # lists ROCm's platform but leaves it inactive, so without this it runs
      # on the CPU. MEASURED on miralda 2026-12-29 with darktable-cltest:
      # ROCm only -> "0 device"; plus mesa.opencl -> 780M, OpenCL ENABLED.
      # On Intel (jens, Iris Xe Gen12) it is Intel's own OpenCL runtime (NEO).
      hardware.graphics.extraPackages =
        lib.optional config.clanarchy.hardware.gpu.amd.enable pkgs.mesa.opencl
        ++ lib.optional config.clanarchy.hardware.gpu.intel.enable pkgs.intel-compute-runtime;

      environment.systemPackages = with pkgs; [
        darktable
        krita
        argyllcms
        displaycal
      ];
    })
  ];
}
