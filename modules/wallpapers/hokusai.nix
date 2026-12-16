# Hokusai prints as Plasma wallpapers — eight of the Thirty-six Views of
# Mount Fuji, in Bigscreen's (and Plasma's) wallpaper selector.
#
# Two selectors, two places:
#   Plasma / Bigscreen   every package under $XDG_DATA_DIRS/wallpapers — `enable`
#   Noctalia (Umbriel)   the files in ~/Pictures/Wallpapers — `users`, as
#                        modules/wallpapers/nix-anarchy.nix does it
# Either way this only offers them; which one is shown stays a choice made
# in the selector, and nix-anarchy's ws1 stays Noctalia's default.
#
# THE SOURCE is Wikimedia Commons (the prints are public domain), at the
# 3840px rendition and NOT the originals: upload.wikimedia.org answers a
# handful of original downloads with 429 and asks clients for the standard
# thumbnail sizes instead (hit 2026-12-05, on the third file). A rendition is
# generated, so its bytes can change if Commons ever re-renders it — a hash
# mismatch here means that, not tampering: re-fetch and update the hash.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.wallpapers.hokusai;

  commons = path: let
    file = lib.last (lib.splitString "/" path);
  in "https://upload.wikimedia.org/wikipedia/commons/thumb/${path}/3840px-${file}";

  prints = {
    GreatWave = {
      title = "The Great Wave off Kanagawa";
      path = "b/b3/Katsushika_Hokusai_-_Thirty-Six_Views_of_Mount_Fuji-_The_Great_Wave_Off_the_Coast_of_Kanagawa_-_Google_Art_Project.jpg";
      hash = "sha256-OABSo2SoRNz6f9cA7vBHlIpnW4YjHZCS3EocGmUbS70=";
    };
    RedFuji = {
      title = "Fine Wind, Clear Morning";
      path = "5/57/Red_Fuji_southern_wind_clear_morning.jpg";
      hash = "sha256-8QphFsoVeLNYVdSKFguxZxY92PZSQA2zn4LwcUhf8wY=";
    };
    Rainstorm = {
      title = "Rainstorm Beneath the Summit";
      path = "7/75/Lightnings_below_the_summit.jpg";
      hash = "sha256-c/7MKgMF8XRmsR4sgEDw6pf80rPfbeR2/hUgA2R6cNU=";
    };
    Ejiri = {
      title = "Ejiri in Suruga Province";
      path = "1/12/Ejiri_in_the_Suruga_province.jpg";
      hash = "sha256-C2nnwDn//dJ2vkSz3K74Z6fIZjtPKdZjvLjsFCr7Hlg=";
    };
    Kajikazawa = {
      title = "Kajikazawa in Kai Province";
      path = "f/fc/Kajikazawa_in_Kai_province.jpg";
      hash = "sha256-V1bztLSPVkbP90XpMGq9O5UA7p7tjLWWRtM8UYUpXyg=";
    };
    Koishikawa = {
      title = "Tea House at Koishikawa, the Morning After a Snowfall";
      path = "0/0b/Tea_house_at_Koishikawa._The_morning_after_a_snowfall.jpg";
      hash = "sha256-dUOUQKJBP6mnFfX65hniqnT8N2PqhGtS9leOMIsvSNQ=";
    };
    Ryogoku = {
      title = "Sunset Across the Ryogoku Bridge";
      path = "2/25/Sunset_across_the_Ryogoku_bridge_from_the_bank_of_the_Sumida_river_at_Onmagayashi.jpg";
      hash = "sha256-HSiuBhFVKz6KEnNlDDKv/UFfxKrQZ4iohVigAPo5oGg=";
    };
    Umegawa = {
      title = "Umegawa in Sagami Province";
      path = "9/94/Umegawa_in_Sagami_province.jpg";
      hash = "sha256-WqBPbqwZv7osmiyTHoribdM0An/hR5Wo670NDEM5jXY=";
    };
  };

  images =
    lib.mapAttrs (id: p:
      pkgs.fetchurl {
        name = "hokusai-${lib.toLower id}.jpg";
        url = commons p.path;
        inherit (p) hash;
        # Commons turns away clients that do not name themselves.
        curlOptsList = ["-A" "nix-wallpaper-fetch/1.0"];
      })
    prints;

  package = pkgs.linkFarm "hokusai-wallpapers" (lib.concatLists (lib.mapAttrsToList (id: p: let
      dir = "share/wallpapers/Hokusai-${id}";
    in [
      {
        name = "${dir}/contents/images/3840x2560.jpg";
        path = images.${id};
      }
      {
        name = "${dir}/metadata.json";
        path = pkgs.writeText "metadata.json" (builtins.toJSON {
          KPlugin = {
            Id = "Hokusai-${id}";
            Name = "Hokusai: ${p.title}";
            Authors = [{Name = "Katsushika Hokusai";}];
            License = "Public Domain";
          };
        });
      }
    ])
    prints));
in {
  options.clanarchy.wallpapers.hokusai = {
    enable = lib.mkEnableOption "Hokusai prints in Plasma's wallpaper selector";
    users = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = ''
        Home Manager users who get the prints in ~/Pictures/Wallpapers, where
        Noctalia's wallpaper picker (Umbriel) finds them.
      '';
    };
  };

  config = {
    environment = lib.mkIf cfg.enable {
      systemPackages = [package];
      pathsToLink = ["/share/wallpapers"];
    };
    home-manager.users = lib.genAttrs cfg.users (_: {
      home.file =
        lib.mapAttrs' (id: img:
          lib.nameValuePair "Pictures/Wallpapers/Hokusai-${id}.jpg" {source = img;})
        images;
    });
  };
}
