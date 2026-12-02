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
  # collides with niri's. niri stays jens' default and autologin session.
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
}
