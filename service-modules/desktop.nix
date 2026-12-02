{lib, ...}:
#
# @clanarchy/desktop — assign each machine a desktop environment via inventory.
#
# Replaces the previous pattern of importing all modules/desktop/*.nix into every
# machine in flake.nix and toggling them with clanarchy.desktop.*.enable options.
# Now each machine is assigned to exactly one desktop role and only that module
# is imported and enabled.
#
# Roles:
#   umbriel — Umbriel Wayland compositor with the Noctalia shell and
#             noctalia-greeter, in one of three flavours (keyboard, mouse,
#             touch — see modules/desktop/umbriel.nix)
#   kde     — KDE Plasma 6 with SDDM
#
# niri and labwc were roles here until 2026-12, when Umbriel replaced both
# (docs/architecture/decisions.md).
#
{
  _class = "clan.service";
  manifest.name = "@clanarchy/desktop";
  manifest.description = "Assign each machine a desktop environment (Umbriel in a flavour, or KDE).";
  manifest.readme = builtins.readFile ./desktop.md;

  roles.umbriel = {
    description = "Umbriel Wayland compositor with the Noctalia shell, keyboard-, mouse- or touch-driven.";
    interface.options = {
      flavour = lib.mkOption {
        type = lib.types.enum ["keyboard" "mouse" "touch"];
        default = "keyboard";
        description = "How the desktop is driven: keyboard (scrolling, niri binds), mouse (floating, title bars, dock) or touch (full-screen windows, edge swipes).";
      };
      display.scale = lib.mkOption {
        type = lib.types.float;
        default = 1.25;
        description = "Output scale factor for the primary display (eDP-1).";
      };
      input.pointerSpeed = lib.mkOption {
        type = lib.types.float;
        # 0.4, as the niri and labwc roles had — the feel every machine has.
        default = 0.4;
        description = "Touchpad/pointer acceleration. Range: -1.0 (slowest) to 1.0 (fastest).";
      };
    };

    perInstance = {settings, ...}: {
      nixosModule = {...}: {
        imports = [../modules/desktop/umbriel.nix];
        clanarchy.desktop.umbriel = {
          enable = true;
          inherit (settings) flavour;
          display.scale = settings.display.scale;
          input.pointerSpeed = settings.input.pointerSpeed;
        };
      };
    };
  };

  roles.kde = {
    description = "KDE Plasma 6 desktop environment with SDDM Wayland session.";
    perInstance = {...}: {
      nixosModule = {...}: {
        imports = [../modules/desktop/kde.nix];
        clanarchy.desktop.kde.enable = true;
      };
    };
  };
}
