# Shared Stylix baseline for all headful clanarchy machines.
#
# Each machine's own stylix.nix imports this and layers on the per-machine
# bits: `stylix.base16Scheme`, `stylix.image`, `stylix.fonts.sizes`.
{
  lib,
  pkgs,
  ...
}: {
  stylix = {
    enable = true;

    # mkDefault, not a plain value: modules/themes/default.nix sets polarity
    # from the machine's chosen palette (modules/themes/palettes.nix), and a
    # light palette overrides this. Machines with no palette take the default.
    polarity = lib.mkDefault "dark";

    # Stylix's release version follows a different cadence than NixOS 26.05;
    # the warning about "different Stylix and NixOS versions" is expected in
    # this pin and safe to silence — we track upstream stylix manually.
    enableReleaseChecks = false;

    fonts = {
      serif = {
        package = pkgs.nerd-fonts.monaspace;
        name = "MonaspiceXe Nerd Font Propo";
      };
      sansSerif = {
        package = pkgs.nerd-fonts.monaspace;
        name = "MonaspiceNe Nerd Font Propo";
      };
      monospace = {
        package = pkgs.nerd-fonts.monaspace;
        name = "MonaspiceAr Nerd Font Mono";
      };
      emoji = {
        package = pkgs.noto-fonts-color-emoji;
        name = "Noto Color Emoji";
      };
    };

    # The fleet's one cursor setting: XCURSOR_* (desktop-common.nix), Umbriel's
    # [input.cursor] and the greeter all read it. Override per machine with
    # stylix.cursor = {package; name; size;}. lgo's laptops also install a few
    # themes to try (modules/users/lgo.nix, cursorThemes).
    cursor = lib.mkDefault {
      package = pkgs.adwaita-icon-theme;
      name = "Adwaita";
      size = 24;
    };

    # Boot splash — Stylix generates a spinner theme from the active scheme.
    targets.plymouth.enable = true;
  };

  # Nobody runs rofi (Noctalia's launcher replaced it) or river, but Stylix's
  # targets still define options Home Manager renamed — `programs.rofi.font`,
  # and `wayland.windowManager.river.settings` (now `river-classic`, Home
  # Manager 2026-12) — one deprecation warning per user on every evaluation.
  # Off until either is used again.
  home-manager.sharedModules = [
    {
      stylix.targets.rofi.enable = false;
      stylix.targets.river.enable = false;
    }
  ];
}
