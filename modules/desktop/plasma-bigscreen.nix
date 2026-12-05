# Plasma Bigscreen (KDE's 10-foot shell), run natively on the host as an
# ordinary session: the "bigscreen" media mode of the HTPC role on ernst
# (modules/roles/htpc.nix), next to Kodi. Tried on jens first, in the
# compositor trial of 2026-12, where it worked — remote input included.
#
# It replaced modules/desktop/bigscreen.nix, ernst's nspawn design, which
# failed for want of a seat: KWin needs an active graphical logind session
# on a seat that owns the DRM device, and a container has neither seat nor
# VT. A plain session has both. Its other blocker — Plasma and Bigscreen from
# two nixpkgs generations — went with the single channel (#368).
#
# What it brings in: plasma6 (KWin, plasmashell, the KDE portal) — but not
# SDDM; the greeter lists the extra sessions ("Plasma Bigscreen", and
# plasma6's own "Plasma").
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.desktop.plasmaBigscreen;

  # ── The Stylix palette as a KDE colour scheme ───────────────────────────────
  # The same base16 → KDE role mapping Stylix's own KDE target uses
  # (stylix modules/kde/hm.nix: colorscheme), written as kdeglobals groups.
  # NOT that target itself: it also pins KDE.LookAndFeelPackage to its own
  # (immutable) and runs plasma-apply-lookandfeel at every login, which would
  # take Bigscreen's own look-and-feel — and with it the homescreen — away.
  stylixColours = config ? stylix && config.stylix.enable;
  c = config.lib.stylix.colors;
  rgb = n: "${c."${n}-rgb-r"},${c."${n}-rgb-g"},${c."${n}-rgb-b"}";
  kdeRoles = {
    BackgroundNormal = rgb "base00";
    BackgroundAlternate = rgb "base01";
    DecorationFocus = rgb "base0D";
    DecorationHover = rgb "base0D";
    ForegroundNormal = rgb "base05";
    ForegroundActive = rgb "base05";
    ForegroundInactive = rgb "base05";
    ForegroundLink = rgb "base05";
    ForegroundVisited = rgb "base05";
    ForegroundNegative = rgb "base08";
    ForegroundNeutral = rgb "base0D";
    ForegroundPositive = rgb "base0B";
  };
  colourEffect = {
    ColorEffect = 0;
    ColorAmount = 0;
    ContrastEffect = 1;
    ContrastAmount = 0.5;
    IntensityEffect = 0;
    IntensityAmount = 0;
  };
  colourScheme = {
    General = {
      ColorScheme = "Stylix";
      Name = "Stylix";
    };
    "ColorEffects:Disabled" = colourEffect;
    "ColorEffects:Inactive" = colourEffect;
    "Colors:Window" = kdeRoles;
    "Colors:View" = kdeRoles;
    "Colors:Button" = kdeRoles;
    "Colors:Tooltip" = kdeRoles;
    "Colors:Complementary" = kdeRoles;
    "Colors:Header" = kdeRoles;
    "Colors:Selection" =
      kdeRoles
      // {
        BackgroundNormal = rgb "base0D";
        BackgroundAlternate = rgb "base0D";
        ForegroundNormal = rgb "base00";
        ForegroundActive = rgb "base00";
        ForegroundInactive = rgb "base00";
        ForegroundLink = rgb "base00";
        ForegroundVisited = rgb "base00";
      };
    WM = {
      activeBlend = rgb "base0A";
      activeBackground = rgb "base00";
      activeForeground = rgb "base05";
      inactiveBlend = rgb "base03";
      inactiveBackground = rgb "base00";
      inactiveForeground = rgb "base05";
    };
  };
  colourSchemeIni = lib.generators.toINI {} colourScheme;
  bigscreenQml = lib.makeSearchPath "lib/qt-6/qml" (with pkgs.kdePackages; [
    kdeconnect-kde
    plasma-nano
    kirigami-addons
    kdeclarative # org.kde.kquickcontrolsaddons
    layer-shell-qt
    ksvg
    kitemmodels
    plasma5support
    # org.kde.plasma.networkmanagement, imported by the homescreen's overlay.
    # plasma6 brings it only with NetworkManager; ernst is networkd, and
    # without the module the homescreen is four lines of QML errors (2026-12-05).
    plasma-nm
  ]);
in {
  options.clanarchy.desktop.plasmaBigscreen = {
    enable = lib.mkEnableOption "Plasma Bigscreen as a session (plasma6, without SDDM)";

    lockOnResume = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Lock the screen when the machine resumes (Plasma's default). Off on
        birte: the deck password exists only as a hash in clan vars, so a
        lock screen there is a lockout, not a boundary.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.desktopManager.plasma6.enable = true;

    # plasma-bigscreen-wayland sources plasma-bigscreen-common-env off PATH.
    environment.systemPackages =
      [pkgs.kdePackages.plasma-bigscreen]
      ++ lib.optional stylixColours (pkgs.writeTextDir "share/color-schemes/Stylix.colors" colourSchemeIni);
    services.displayManager.sessionPackages = [pkgs.kdePackages.plasma-bigscreen];

    # Realtime scheduling for PipeWire. It came with the Umbriel desktop
    # (desktop-common.nix) on both couch machines until 2026-12, and plasma6
    # does not bring it: without it PipeWire's data loop runs at normal
    # priority — the regime ernst's TrueHD dropouts of 2026-11 were measured
    # in, and where a handheld's audio crackles under load.
    security.rtkit.enable = true;

    # ── Colours: the Stylix palette, for every Plasma surface ─────────────────
    # /etc/xdg/kdeglobals is every user's default, so Bigscreen, its apps and
    # KWin's decorations follow the palette with no per-user setup (ernst's
    # go has no Home Manager config at all). A scheme picked in System
    # Settings still wins: it lands in ~/.config/kdeglobals. The same scheme
    # is installed as "Stylix", so it can be picked back.
    environment.etc."xdg/kdeglobals" = lib.mkIf stylixColours {text = colourSchemeIni;};
    # (The "Stylix" scheme file is in environment.systemPackages above.)

    # ...and Stylix's own KDE target off for every Home Manager user here, for
    # the look-and-feel reason above. It had a second fault besides: for a user
    # named `admin` it does not even build — its writeShellApplication's
    # `username=admin` line fails ShellCheck SC2209 (MEASURED: ernst's build
    # failed on stylix-kde-apply-plasma-theme the moment Bigscreen became its
    # desktop, 2026-12-04; birte carried an admin-only fix for the same).
    # (In the sharedModules list below.)

    # ── DrKonqi: a fork bomb on a couch machine ─────────────────────────────
    # nixpkgs' plasma6 module wires drkonqi-coredump-processor@ to EVERY
    # systemd-coredump@ instance, so any coredump starts a launcher in the
    # crashing user's session. In the couch session that launcher cannot start
    # (gamescope's DISPLAY → Qt's xcb plugin → libxcb-cursor missing → qFatal),
    # its abort is a coredump, which starts another processor… Observed on
    # ernst 2026-09-04: 180,363 launcher coredumps (3 GB) in eight minutes
    # after one Kodi crash (#135). `environment.plasma6.excludePackages` does
    # not help — it filters systemPackages, not the unit wiring. Crashes are
    # still recorded by systemd-coredump; only the "report to KDE" dialog goes.
    systemd.services."drkonqi-coredump-processor@".wantedBy = lib.mkForce [];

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
      LockOnResume=${lib.boolToString cfg.lockOnResume}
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
    # — the Umbriel desktop would lose the Stylix Qt theme (and Stylix warns it
    # supports only qtct). Pin what the machine has without Plasma; the Plasma
    # sessions get KDE's own values from the env script below.
    stylix.targets.qt.platform = lib.mkForce "qtct";

    # plasma6 also swaps SSH_ASKPASS for ksshaskpass (KWallet-backed) in every
    # session. Keep the askpass the machine has without Plasma.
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
    # keeps running after logout (an autologin session holds it). The next
    # Umbriel session then inherited KDE_FULL_SESSION=true,
    # KDE_SESSION_VERSION=6, PLASMA_*, QML_IMPORT_PATH and Plasma's Qt values
    # (QT_STYLE_OVERRIDE=Breeze). Found on jens 2026-12-02: the Nextcloud
    # client's QtKeychain reads KDE_FULL_SESSION as "this is Plasma", switched
    # from gnome-keyring to KWallet, and asked for a wallet password the
    # one-password boot never unlocks; Qt apps lost the Stylix (kvantum) look.
    #
    # So every session that is NOT KDE removes those variables before
    # graphical-session.target (i.e. before XDG autostart, Nextcloud included)
    # and restores the user's own Qt values from Home Manager.
    home-manager.sharedModules =
      lib.optional (config ? stylix) {
        stylix.targets.kde.enable = lib.mkForce false;
      }
      ++ [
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
  };
}
