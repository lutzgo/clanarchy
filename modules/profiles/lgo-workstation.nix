# lgo's workstation: what miralda and jens share. A machine enables it and
# keeps only what differs (hardware, disk, gaps, extra modprobe lines).
{
  config,
  lib,
  ...
}: let
  cfg = config.clanarchy.profiles.lgoWorkstation;
in {
  options.clanarchy.profiles.lgoWorkstation = {
    enable = lib.mkEnableOption "lgo's workstation profile (Umbriel, rose-pine, apps, tablet, Syncthing)";
    # Only where there is no built-in digitizer: a convertible's pen may be
    # driven by exactly this module (jens).
    blacklistWacom = lib.mkEnableOption "blacklisting wacom as well as hid_uclogic";
  };

  config = lib.mkIf cfg.enable {
    clanarchy.users.lgo.enable = true;

    # One passphrase at boot: the cached LUKS passphrase unlocks gnome-keyring
    # after autologin. lgo's password MUST equal the LUKS passphrase; nothing
    # checks it, a mismatch just leaves the keyring locked.
    clanarchy.singlePasswordBoot = {
      enable = true;
      user = "lgo";
    };

    # English everywhere; Right Alt is Compose (Compose " a → ä, s s → ß).
    clanarchy.locale = {
      language = "en_US";
      keyboard.layout = "us";
      keyboard.options = "compose:ralt";
    };

    clanarchy.display.scale = lib.mkDefault 1.25;
    clanarchy.theme = "rose-pine"; # modules/themes/palettes.nix
    clanarchy.wallpapers.hokusai.users = ["lgo"];
    clanarchy.wallpapers.nixAnarchy.default = "ws2"; # Noctalia default

    # Umbriel driven by keyboard (lgo's look: modules/users/lgo.nix), with
    # fingerprint login, the greeter, and a Steam session (library /games/lgo).
    clanarchy.desktop.umbriel = {
      enable = true;
      fprintd.enable = true;
    };
    clanarchy.desktop.greeter.enable = true;
    clanarchy.desktop.gamescope = {
      enable = true;
      users = ["lgo"];
    };

    # ZSA Voyager: udev rules + Keymapp (modules/hardware/zsa.nix).
    clanarchy.hardware.zsa.enable = true;

    clanarchy.apps = {
      graphics.simple.enable = true;
      graphics.power.enable = true;
      media.enable = true;
      communication.enable = true;
      containers.enable = true;
      flatpak.enable = true;
      desktopTools.enable = true;
    };

    # OpenTabletDriver for the Huion Kamvas Pro 24 on the desk.
    hardware.opentabletdriver.enable = true;
    # The NixOS unit restarts on failure with no delay, so a crash at session
    # start exhausts the burst limit at once. Always restart, 5 s apart, up to
    # 10 times in 2 minutes. (mkForce: upstream sets RestartSec = 3 itself.)
    systemd.user.services.opentabletdriver = {
      serviceConfig = {
        Restart = lib.mkForce "always";
        RestartSec = lib.mkForce "5s";
      };
      unitConfig = {
        StartLimitBurst = 10;
        StartLimitIntervalSec = 120;
      };
    };
    # hid_uclogic grabs the tablet before OTD when it is connected at boot.
    # extraModprobeConfig also lands in the initrd, so it wins before udev.
    boot.extraModprobeConfig =
      "blacklist hid_uclogic\n"
      + lib.optionalString cfg.blacklistWacom "blacklist wacom\n";

    # Syncthing as lgo (writes /home/lgo/Public); state survives the rollback.
    services.syncthing.user = "lgo";
    environment.persistence."/persist".directories = ["/var/lib/syncthing"];
  };
}
