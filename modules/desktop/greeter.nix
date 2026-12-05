# noctalia-greeter under greetd — the fleet's greeter, on every headful machine
# but birte (Jovian's Gaming Mode is built on SDDM: its "Switch to Desktop"
# and its return both write temporary SDDM login configs, jovian
# modules/steam/autostart.nix).
#
# Imported headful-wide (lib/mk-machine.nix) and by machines/ernst/htpc.nix;
# inert until a machine sets `clanarchy.desktop.greeter.enable`. Lists every
# session the machine registers: Umbriel, Steam (gamescope), Plasma Bigscreen.
{
  config,
  lib,
  ...
}: let
  cfg = config.clanarchy.desktop.greeter;
in {
  options.clanarchy.desktop.greeter.enable = lib.mkEnableOption ''
    noctalia-greeter under greetd: its own small compositor, appearance synced
    from the users' Noctalia shells (and so from Stylix) — see
    modules/desktop/noctalia-hm.nix. regreet was the fleet greeter until
    2026-12'';

  config = lib.mkIf cfg.enable {
    # Persist the greeter's state so it remembers the last session across
    # reboots (root rolls back): sync.toml (last session and the appearance
    # Noctalia syncs). Its greeter.toml is a Nix store link the module
    # recreates on every boot.
    environment.persistence."/persist".directories = ["/var/lib/noctalia-greeter"];

    # greeter.toml is DECLARATIVE ("UI and Sync never write this", per the
    # binary): keyboard, cursor and auth come from here. Colours, wallpaper,
    # theme mode and font are NOT set here — the user's Noctalia shell syncs
    # them into sync.toml whenever they change (shell.greeter_sync.auto_sync
    # in noctalia-hm.nix), so the greeter follows Stylix through Noctalia
    # rather than through a second, hand-written palette mapping.
    # passwordlessSyncUsers lets that sync run without a polkit prompt; the
    # machine names its users.
    services.displayManager.noctalia-greeter = {
      enable = true;
      settings = {
        keyboard =
          {inherit (config.clanarchy.locale.keyboard) layout;}
          // lib.optionalAttrs (config.clanarchy.locale.keyboard.variant != null) {
            inherit (config.clanarchy.locale.keyboard) variant;
          }
          // lib.optionalAttrs (config.clanarchy.locale.keyboard.options != null) {
            inherit (config.clanarchy.locale.keyboard) options;
          };
        # An empty submit is how a fingerprint login starts (as on regreet).
        auth.allow_empty_password = lib.mkDefault config.services.fprintd.enable;
        # Scale before the first sync, too. Without it the greeter picked its
        # own (too large on jens' 186-PPI panel) until Noctalia had synced
        # `[output] scales` into sync.toml. greeter.toml wins over sync.toml,
        # so this is the value from then on as well. mkDefault: ernst's TV
        # wants a scale of its own without the console font that
        # clanarchy.display.scale brings.
        output.scale = lib.mkDefault config.clanarchy.display.scale;
      };
      # Every desktop user's Noctalia syncs its look (and last session) to the
      # greeter, without a polkit prompt.
      passwordlessSyncUsers =
        lib.attrNames (lib.filterAttrs (_: u: u.isNormalUser) config.users.users);
      cursorTheme = lib.mkIf (config ? stylix && config.stylix.cursor != null) {
        inherit (config.stylix.cursor) name package;
      };
    };

    # accounts-daemon — user enumeration (org.freedesktop.Accounts) for the
    # greeter's user list and avatars.
    services.accounts-daemon.enable = true;
  };
}
