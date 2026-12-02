# Plasma Bigscreen (KDE's 10-foot shell) as one more greetd session on jens,
# beside niri, labwc and Umbriel — part of the compositor trial
# (docs/guides/compositor-trial.md). Imported by machines/jens; goes when the
# trial does.
#
# NOT modules/desktop/bigscreen.nix, which is ernst's parked nspawn design.
# That one failed for want of a seat: KWin needs an active graphical logind
# session on a seat that owns the DRM device, and a container has neither
# seat nor VT. A plain session on jens has both. Its other blocker — Plasma
# and Bigscreen coming from two nixpkgs generations — went with the single
# channel (#368): both are 6.8.x here.
#
# What it brings in: plasma6 (KWin, plasmashell, the KDE portal) — but not
# SDDM; regreet stays the greeter and simply lists the extra sessions
# ("Plasma Bigscreen", and plasma6's own "Plasma").
{
  lib,
  pkgs,
  ...
}: let
  bigscreenQml = lib.makeSearchPath "lib/qt-6/qml" (with pkgs.kdePackages; [
    kdeconnect-kde
    plasma-nano
    kirigami-addons
    kdeclarative # org.kde.kquickcontrolsaddons
    layer-shell-qt
    ksvg
    kitemmodels
    plasma5support
  ]);
in {
  services.desktopManager.plasma6.enable = true;

  # plasma-bigscreen-wayland sources plasma-bigscreen-common-env off PATH.
  environment.systemPackages = [pkgs.kdePackages.plasma-bigscreen];
  services.displayManager.sessionPackages = [pkgs.kdePackages.plasma-bigscreen];

  # plasma6 claims the default session ("plasma") at normal priority, which
  # collides with niri's. niri stays the default session (autologin: Umbriel).
  services.displayManager.defaultSession = lib.mkForce "niri";

  # ── Idle in Plasma: same rule as the other sessions ───────────────────────
  # Lock and screen-off only on battery (modules/desktop/noctalia-hm.nix).
  # swayidle runs in Plasma too (graphical-session.target) and applies that
  # rule; KWin implements ext-idle-notify and kscreenlocker answers
  # `loginctl lock-session`. So Plasma's own timers are switched off rather
  # than taught a second copy of the rule: no timed autolock (locking on
  # resume stays), and on AC no dimming, screen-off or suspend. KConfig reads
  # /etc/xdg as defaults, so a setting changed in System Settings still wins.
  environment.etc."xdg/kscreenlockerrc".text = ''
    [Daemon]
    Autolock=false
  '';
  environment.etc."xdg/powerdevilrc".text = ''
    [AC][Display]
    DimDisplayWhenIdle=false
    TurnOffDisplayWhenIdle=false

    [AC][SuspendAndShutdown]
    AutoSuspendAction=0
  '';

  # With plasma6 enabled, Stylix's qt target switches its platform from
  # "qtct" to "kde" (modules/qt/nixos.nix: plasma6.enable → "kde"), and with
  # it QT_QPA_PLATFORMTHEME qt5ct → kde and kvantum → breeze for EVERY session
  # — lgo's niri/labwc/Umbriel would lose the Stylix Qt theme (and Stylix
  # warns it supports only qtct). Pin what jens has without Plasma; the
  # Plasma sessions then run with Stylix's Qt theme too.
  stylix.targets.qt.platform = lib.mkForce "qtct";

  # plasma6 also swaps SSH_ASKPASS for ksshaskpass (KWallet-backed) in every
  # session. Keep the askpass jens has without Plasma.
  programs.ssh.askPassword = lib.mkForce "${pkgs.x11_ssh_askpass}/libexec/x11-ssh-askpass";

  # ...but Plasma cannot run on Stylix's Qt settings. QT_STYLE_OVERRIDE=kvantum
  # (from lgo's HM session vars) makes Plasma's QML look for a "kvantum"
  # controls style that does not exist: Bigscreen's homescreen applet and
  # KWin's overview failed to load ("module \"kvantum\" is not installed") and
  # the session was a grey screen (jens, 2026-12-02). startplasma sources
  # $XDG_CONFIG_DIRS/plasma-workspace/env/*.sh and hands the result to the
  # session's units, so KDE's own values apply in Plasma sessions only.
  #
  # The same script fills a packaging gap: Bigscreen's homescreen imports QML
  # modules its nixpkgs package does not carry (first failure on jens:
  # 'module "org.kde.kdeconnect" is not installed'; plasma-nano's nanoshell,
  # kirigami-addons, … follow). Added to the QML path of Plasma sessions only —
  # NOT environment.systemPackages: kdeconnect-kde there would bring its
  # daemon's autostart into every session and fight Valent for port 1716.
  # Without the daemon the KDE Connect indicator simply stays empty.
  environment.etc."xdg/plasma-workspace/env/10-clanarchy-qt.sh".text = ''
    export QT_QPA_PLATFORMTHEME=kde
    export QT_STYLE_OVERRIDE=Breeze
    export QML_IMPORT_PATH=${bigscreenQml}''${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}
  '';

  # ── Plasma's environment outlives the Plasma session ─────────────────────
  # startplasma pushes its variables into the systemd user manager, which
  # keeps running after logout (lgo's autologin session holds it). The next
  # niri/labwc/Umbriel session then inherited KDE_FULL_SESSION=true,
  # KDE_SESSION_VERSION=6, PLASMA_*, QML_IMPORT_PATH and Plasma's Qt values
  # (QT_STYLE_OVERRIDE=Breeze). Found on jens 2026-12-02: the Nextcloud
  # client's QtKeychain reads KDE_FULL_SESSION as "this is Plasma", switched
  # from gnome-keyring to KWallet, and asked for a wallet password the
  # one-password boot never unlocks; Qt apps lost the Stylix (kvantum) look.
  #
  # So every session that is NOT KDE removes those variables before
  # graphical-session.target (i.e. before XDG autostart, Nextcloud included)
  # and restores the user's own Qt values from Home Manager.
  home-manager.sharedModules = [
    ({
      config,
      lib,
      pkgs,
      ...
    }: let
      sc = "${pkgs.systemd}/bin/systemctl --user";
      qt = lib.filterAttrs (n: _: lib.elem n ["QT_QPA_PLATFORMTHEME" "QT_STYLE_OVERRIDE"]) config.home.sessionVariables;
      notKde = pkgs.writeShellScript "session-is-not-kde" ''
        case "$(${sc} show-environment | ${pkgs.gnused}/bin/sed -n 's/^XDG_CURRENT_DESKTOP=//p')" in
          *KDE*) exit 1 ;;
          *) exit 0 ;;
        esac
      '';
      cleanup = pkgs.writeShellScript "shed-plasma-env" ''
        vars=$(${sc} show-environment | ${pkgs.gnugrep}/bin/grep -oE '^(KDE_[A-Z_]+|PLASMA_[A-Z_]+|QML_IMPORT_PATH)=' | ${pkgs.coreutils}/bin/tr -d '=')
        if [ -n "$vars" ]; then
          # shellcheck disable=SC2086
          ${sc} unset-environment $vars
          echo "removed: $vars"
        fi
        ${
          if qt == {}
          then "${sc} unset-environment QT_QPA_PLATFORMTHEME QT_STYLE_OVERRIDE"
          else "${sc} set-environment ${lib.concatStringsSep " " (lib.mapAttrsToList (n: v: "${n}=${toString v}") qt)}"
        }
      '';
    in {
      systemd.user.services.shed-plasma-env = {
        Unit = {
          Description = "Remove a previous Plasma session's environment (non-KDE sessions)";
          Before = ["graphical-session.target"];
          PartOf = ["graphical-session.target"];
        };
        Service = {
          Type = "oneshot";
          ExecCondition = "${notKde}";
          ExecStart = "${cleanup}";
        };
        Install.WantedBy = ["graphical-session.target"];
      };
    })
  ];
}
