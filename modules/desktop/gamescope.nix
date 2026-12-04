# Steam with its Big Picture UI under gamescope — the fleet's gaming stack.
#
#   laptops   a "Steam" session at the greeter (noctalia-greeter lists it
#             beside Umbriel); Steam's "Switch to Desktop" ends it back to the
#             greeter.
#   ernst     the gaming arm of the couch switcher (modules/roles/htpc.nix),
#             which runs `steam-gamescope` itself and ships its own
#             steamos-session-select.
#   birte     Steam only: Jovian brings its own gamescope session (session
#             off) and manages its library on @games itself (libraryRoot off).
#
# Imported headful-wide (lib/mk-machine.nix) and by machines/ernst/htpc.nix;
# inert until a machine sets `clanarchy.desktop.gamescope.enable`.
# It replaced modules/gaming-common.nix (2026-12).
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.desktop.gamescope;
  normalUsers = lib.attrNames (lib.filterAttrs (_: u: u.isNormalUser) config.users.users);
  users =
    if cfg.users == null
    then normalUsers
    else cfg.users;

  # Steam's "Switch to Desktop" (and "Exit to desktop") runs this. On a
  # laptop there is no desktop INSIDE the session to switch to: ending the
  # session returns to the greeter, where Umbriel is one choice away.
  sessionSelect = pkgs.writeShellApplication {
    name = "steamos-session-select";
    runtimeInputs = [pkgs.systemd];
    text = ''
      # Any argument ("plasma", "desktop", …): leave the gamescope session.
      if [ -n "''${XDG_SESSION_ID:-}" ]; then
        exec loginctl terminate-session "$XDG_SESSION_ID"
      fi
      exec steam -shutdown
    '';
  };
in {
  # Non-Steam library entries (clanarchy.gaming.shortcuts), merged into
  # Steam's binary shortcuts.vdf at boot — used by the couch role on ernst.
  imports = [../gaming-shortcuts.nix];

  options.clanarchy.desktop.gamescope = {
    enable = lib.mkEnableOption "Steam (with Proton-GE), and Steam Big Picture under gamescope as a session";

    users = lib.mkOption {
      type = lib.types.nullOr (lib.types.listOf lib.types.str);
      default = null;
      example = ["lgo"];
      description = ''
        Who plays: their `.steam` is persisted and their library is placed
        under `libraryRoot`. Null means every normal user of the machine.
      '';
    };

    libraryRoot = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "/games";
      example = "/srv/games";
      description = ''
        Each user's Steam library lives in `<libraryRoot>/<user>`, linked to
        `~/.local/share/Steam` by a tmpfiles `L+` rule — on the btrfs `@games`
        subvolume (or a dataset), outside the rollback path and outside the
        impermanence bind-mounts (docs/architecture/decisions.md, "Game
        libraries sit outside the rollback path"). Null leaves the library to
        the machine (birte: one library on `/games`, shared with RetroDECK).
      '';
    };

    session = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          nixpkgs' gamescope Steam session (`programs.steam.gamescopeSession`):
          a "Steam" entry at the greeter, and `steam-gamescope` for the couch
          switcher. Off on birte, whose Gaming Mode is Jovian's.
        '';
      };
      desktopSwitch.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          A `steamos-session-select` that ends the session, so Steam's "Switch
          to Desktop" returns to the greeter. Off where something else
          provides that command (the couch role on ernst, Jovian on birte).
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.all (u: config.users.users ? ${u}) users;
        message = "clanarchy.desktop.gamescope.users names a user that is not declared: ${toString users}";
      }
    ];

    programs.steam = {
      enable = true;
      extraCompatPackages = [pkgs.proton-ge-bin];
      gamescopeSession.enable = cfg.session.enable;
    };

    environment.systemPackages =
      lib.optional (cfg.session.enable && cfg.session.desktopSwitch.enable) sessionSelect;

    # The Steam runtime bootstrap lives in ~/.steam, which the rollback would
    # take; the library itself is linked out below.
    environment.persistence."/persist".users = lib.genAttrs users (_: {
      directories = [".steam"];
    });

    systemd.tmpfiles.rules = lib.optionals (cfg.libraryRoot != null) (lib.concatMap (u: let
        uu = config.users.users.${u};
      in [
        # A fresh subvolume or dataset is root:root; Steam must own its library.
        "d ${cfg.libraryRoot}/${u} 0700 ${u} ${uu.group} - -"
        # `L+` re-forces the link on every boot, after the rollback, whatever the
        # persisted ~/.local/share holds.
        "L+ ${uu.home}/.local/share/Steam - - - - ${cfg.libraryRoot}/${u}"
      ])
      users);
  };
}
