# Home Manager side of the Umbriel trial session (modules/desktop/umbriel.nix).
#
# Writes ~/.config/umbriel/config.toml from Nix and validates it at BUILD
# time with `umbriel config validate`, the same way Noctalia v5's own config
# is checked. Umbriel reloads the file on save; HM replaces the symlink, which
# it also picks up.
#
# The aim is lgo's niri desktop, translated — the same binds where Umbriel has
# the action, the same look (niri-look.nix: no border, accent glow, blur,
# 10px corners, translucent windows), so that the resource numbers compare a
# compositor with a compositor and not a plain config with a decorated one.
# Values that have a niri option are READ from it when niri is also enabled
# here (jens), so a change to the niri look moves this one too.
#
# Layouts: workspaces 1-8 scroll like niri; workspace 9 is stacking, the
# labwc way of working, to judge whether one compositor covers both.
{
  pkgs,
  config,
  lib,
  osConfig,
  ...
}: let
  umbriel = osConfig.programs.umbriel.package;
  noctalia = lib.getExe config.programs.noctalia.package;
  c = config.lib.stylix.colors;
  ucfg = osConfig.clanarchy.desktop.umbriel;
  # The niri look, where niri is also on this machine; plain defaults otherwise.
  niri =
    if (osConfig.clanarchy.desktop ? niri) && osConfig.clanarchy.desktop.niri.enable
    then osConfig.clanarchy.desktop.niri
    else null;
  opacity =
    if niri != null
    then niri.opacity
    else {
      focused = 1.0;
      unfocused = 1.0;
      terminal = 1.0;
      opaqueApps = [];
      extraOpaqueApps = [];
    };

  # `uwsm app --` without UWSM: each launched app in its own transient scope,
  # so it is accounted and killed separately from the compositor.
  run = cmd: "spawn systemd-run --user --scope --collect --quiet -- ${cmd}";
  noct = args: "spawn ${noctalia} msg ${args}";
  once = action: {
    inherit action;
    repeat = false;
  };
  locked = action: {
    inherit action;
    allow_when_locked = true;
  };

  workspaceBinds = lib.listToAttrs (lib.concatMap (n: let
    i = toString n;
  in [
    (lib.nameValuePair "Mod+${i}" "workspace-switch ${i}")
    (lib.nameValuePair "Mod+Shift+${i}" "window-move-to-workspace ${i}")
  ]) (lib.range 1 9));

  oskToggle = "pkill -x wvkbd-mobintl || systemd-run --user --scope --collect --quiet -- wvkbd-mobintl -L 250 -H 500";

  settings = {
    general = {
      # Noctalia and the rest start as systemd units (below), not from here.
      autostart = [];
      xwayland = true;
    };

    environment = {
      NOCTALIA_PAM_SERVICE = "noctalia";
    };

    output."eDP-1" = {
      scale = ucfg.display.scale;
      # The FW12 panel is SDR. VRR and tearing stay at Umbriel's defaults
      # (disabled/false) until `umbriel outputs` on jens shows the panel
      # advertises VRR — recorded by scripts/compositor-bench.sh.
      hdr = "off";
    };

    # No lid events: niri-hm.nix's lid handler (externals off while closed)
    # is about docking, and not part of what this trial compares.

    input = {
      keyboard =
        {inherit (osConfig.clanarchy.locale.keyboard) layout;}
        // lib.optionalAttrs (osConfig.clanarchy.locale.keyboard.variant != null) {
          inherit (osConfig.clanarchy.locale.keyboard) variant;
        }
        // lib.optionalAttrs (osConfig.clanarchy.locale.keyboard.options != null) {
          inherit (osConfig.clanarchy.locale.keyboard) options;
        };
      touchpad = {
        tap = true;
        natural_scroll = true;
        disable_while_typing = true;
        sensitivity = ucfg.input.pointerSpeed;
        # Explicit, as niri behaves: the ZSA Voyager registers a "Touchpad"
        # and a mouse of its own, and on jens it comes and goes with the dock
        # (folding into tablet mode unplugs it). Both touchpad dropouts in
        # the trial followed such a re-plug. Suspected, not proven — the
        # schema gives this option no default.
        disable_on_external_mouse = false;
      };
      mouse.sensitivity = ucfg.input.pointerSpeed;
      touch.map_to_output = "eDP-1";
      # The pen too: unmapped it spans the whole layout, which a 90°
      # rotation turns sideways — the pen drifted on jens once
      # umbriel-autorotate rotated the panel (2026-12-02).
      tablet.map_to_output = "eDP-1";
    };

    appearance = {
      corner_radius =
        if niri != null
        then builtins.floor niri.cornerRadius
        else 10;
      border_width = 0;
      prefer_no_csd = true;
      blur = {
        passes =
          if niri != null
          then niri.blur.passes
          else 2;
        noise =
          if niri != null
          then niri.blur.noise
          else 0.02;
        saturation =
          if niri != null
          then niri.blur.saturation
          else 1.1;
      };
      # niri-look: an accent glow, no offset.
      shadow = {
        enabled = true;
        softness = 15;
        offset_x = 0;
        offset_y = 0;
      };
    };

    colors = {
      accent_primary = "#${c.base0D}ff";
      accent_secondary = "#${c.base0E}ff";
      background = "#${c.base00}ff";
      text_primary = "#${c.base05}ff";
      text_muted = "#${c.base04}ff";
      error = "#${c.base08}ff";
      warning = "#${c.base0A}ff";
      shadow = "#${c.base0D}50";
      border = {
        focused = "#${c.base0D}ff";
        unfocused = "#${c.base02}ff";
        outer = "#${c.base01}ff";
      };
    };

    layout = {
      mode = "scrolling";
      gap =
        if niri != null
        then niri.gaps
        else 8;
      extent_presets = [0.333 0.5 0.667];
      scrolling.default_extent_fraction = 0.5;
    };

    workspace = [
      {
        index = 9;
        layout.mode = "stacking";
      }
    ];

    # niri-hm.nix turns niri's hot corner off (it sits on maximised windows'
    # controls); same here.
    hot_corners.top_left.enabled = false;

    # Defining [keybinds] replaces Umbriel's built-in set, so this is the
    # whole list. Same keys as niri-hm.nix where Umbriel has the action.
    keybinds =
      {
        # Apps
        "Mod+Return" = once (run "foot");
        "Mod+Shift+Return" = once (run "foot -T scratch");
        "Mod+Space" = noct "panel-toggle launcher";
        "Mod+C" = noct "panel-toggle clipboard";
        "Mod+F" = once (run "foot -e yazi");
        "Mod+P" = once (run "keepassxc");

        # Focus / move (niri: H/L columns, J/K workspaces)
        "Mod+H" = "window-focus-left";
        "Mod+L" = "window-focus-right";
        "Mod+J" = "workspace-next";
        "Mod+K" = "workspace-previous";
        "Mod+Left" = "window-focus-left";
        "Mod+Right" = "window-focus-right";
        "Mod+Down" = "window-focus-down";
        "Mod+Up" = "window-focus-up";
        "Mod+Shift+H" = "column-move-left";
        "Mod+Shift+L" = "column-move-right";
        "Mod+Shift+J" = "window-move-to-workspace-next";
        "Mod+Shift+K" = "window-move-to-workspace-previous";
        "Mod+Ctrl+H" = "output-focus-left";
        "Mod+Ctrl+L" = "output-focus-right";
        "Mod+Ctrl+K" = "output-focus-up";
        "Mod+Ctrl+J" = "output-focus-down";
        "Mod+Shift+Ctrl+H" = "column-move-to-output-left";
        "Mod+Shift+Ctrl+L" = "column-move-to-output-right";
        "Mod+Shift+Ctrl+K" = "column-move-to-output-up";
        "Mod+Shift+Ctrl+J" = "column-move-to-output-down";

        # Window state
        "Mod+Q" = once "window-close";
        "Mod+V" = once "window-toggle-floating";
        "Mod+M" = once "window-toggle-maximize";
        "Mod+F11" = once "window-toggle-fullscreen";
        "Mod+R" = "window-cycle-primary-extent";
        "Mod+Minus" = "window-modify-primary-extent -0.1";
        "Mod+Equal" = "window-modify-primary-extent +0.1";
        "Mod+Shift+Minus" = "window-modify-secondary-extent -0.1";
        "Mod+Shift+Equal" = "window-modify-secondary-extent +0.1";
        "Mod+BracketLeft" = "window-consume-left";
        "Mod+BracketRight" = "window-consume-right";
        "Mod+W" = once "column-toggle-tabbed";
        "Mod+Tab" = once "overview-toggle";

        # Session
        "Mod+Shift+E" = once "session-quit";
        "Mod+Shift+Escape" = {
          action = "shortcuts-inhibit-toggle";
          allow_when_inhibited = true;
          repeat = false;
        };

        # Screenshots
        "Print" = noct "screenshot-region";
        "Mod+Print" = noct "screenshot-fullscreen";

        # Media, volume, brightness — through Noctalia for its OSD; usable
        # while locked, as Umbriel's own defaults have them.
        "XF86AudioRaiseVolume" = locked (noct "volume-up");
        "XF86AudioLowerVolume" = locked (noct "volume-down");
        "XF86AudioMute" = locked (noct "volume-mute");
        "XF86AudioPlay" = locked (noct "media toggle");
        "XF86AudioNext" = locked (noct "media next");
        "XF86AudioPrev" = locked (noct "media previous");
        "XF86MonBrightnessUp" = locked (noct "brightness-up");
        "XF86MonBrightnessDown" = locked (noct "brightness-down");
      }
      // workspaceBinds
      // lib.optionalAttrs osConfig.clanarchy.hardware.convertible.enable {
        "Mod+O" = once "spawn sh -c '${oskToggle}'";
      };

    # Opacity and blur, after niri's rules: translucent + blurred when
    # unfocused, the focused baseline otherwise, foot at its own value, and
    # apps that draw their own canvas held opaque while focused.
    window_rule = [
      {blur = true;}
      {
        match.is_focused = true;
        opacity = opacity.focused;
      }
      {
        match.is_focused = false;
        opacity = opacity.unfocused;
      }
      {
        match.app_id = "^foot$";
        match.is_focused = true;
        opacity = opacity.terminal;
      }
      {
        match.app_id = opacity.opaqueApps ++ opacity.extraOpaqueApps;
        match.is_focused = true;
        opacity = 1.0;
      }
      {
        match.title = "^scratch$";
        default_floating = true;
      }
      {
        match.app_id = "^dev.noctalia.Noctalia$";
        default_floating = true;
        default_floating_size_px = {
          width = 1020;
          height = 900;
        };
      }
      {
        match.app_id = "^dev.noctalia.UmbrielSharePicker$";
        default_floating = true;
        default_floating_size_px = {
          width = 800;
          height = 600;
        };
      }
      {
        match.title = "^(Picture-in-Picture|Picture in picture)$";
        default_floating = true;
        default_position = {
          x = 20;
          y = 20;
          anchor = "bottom_right";
        };
      }
    ];

    # Noctalia's surfaces, as in Umbriel's shipped config.
    layer_rule = [
      {
        match.namespace = "^noctalia-(bar-[^\"]+|notification|dock|panel|attached-panel|osd|desktop-widget-[^\"]*)$";
        blur = true;
        blur_ignore_alpha = 0.5;
        blur_popups = true;
      }
      {
        match.namespace = "^noctalia-(notification|dock|panel|attached-panel|osd)$";
        blur_optimized = false;
      }
    ];
  };

  raw = (pkgs.formats.toml {}).generate "umbriel-config.toml" settings;
  conv = osConfig.clanarchy.hardware.convertible;
  rotate = (osConfig.clanarchy.hardware ? convertible) && conv.enable && conv.autoRotate.enable;
  rotateOutput = conv.autoRotate.output;
in {
  imports = [./noctalia-hm.nix];

  config = lib.mkIf (osConfig.clanarchy.desktop ? umbriel && osConfig.clanarchy.desktop.umbriel.enable) {
    xdg.configFile."umbriel/config.toml".source = pkgs.runCommand "umbriel-config.toml" {} ''
      export HOME=$TMPDIR XDG_CONFIG_HOME=$TMPDIR/cfg
      ${umbriel}/bin/umbriel config validate -c ${raw}
      cp ${raw} $out
    '';

    # Noctalia, KeePassXC: started by the session target rather than by the
    # compositor. Only umbriel-session.target pulls these, so they never run
    # under niri or labwc (which start their own Noctalia).
    systemd.user.services.noctalia-umbriel = {
      Unit = {
        Description = "Noctalia shell (Umbriel session)";
        PartOf = ["umbriel-session.target"];
        After = ["umbriel.service"];
      };
      Service = {
        ExecStart = noctalia;
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = ["umbriel-session.target"];
    };

    # Auto-rotation, Umbriel's counterpart of iio-niri (convertible.nix):
    # Umbriel has no sensor integration, but its output transform can be set
    # at runtime (`umbriel config set`, an override that lasts until the
    # compositor exits). monitor-sensor (iio-sensor-proxy) prints the initial
    # orientation and every change; the mapping is iio-niri's default, so both
    # sessions turn the same way. stdbuf: monitor-sensor's stdout is a pipe
    # here, and block buffering would delay every rotation.
    systemd.user.services.umbriel-autorotate = lib.mkIf rotate {
      Unit = {
        Description = "Rotate eDP with the accelerometer (Umbriel session)";
        PartOf = ["umbriel-session.target"];
        After = ["umbriel.service"];
      };
      Service = {
        ExecStart = "${pkgs.writeShellScript "umbriel-autorotate" ''
          ${pkgs.coreutils}/bin/stdbuf -oL ${pkgs.iio-sensor-proxy}/bin/monitor-sensor --accel |
            while IFS= read -r line; do
              case "$line" in
                *normal*) t=normal ;;
                *left-up*) t=90 ;;
                *right-up*) t=270 ;;
                *bottom-up*) t=180 ;;
                *) continue ;;
              esac
              # The value is parsed as TOML: a bare 90 is an integer and a bare
              # normal is invalid; the option wants a string ("90", "normal").
              ${umbriel}/bin/umbriel config set output.${rotateOutput}.transform "\"$t\"" ||
                echo "umbriel-autorotate: could not set $t" >&2
            done
        ''}";
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = ["umbriel-session.target"];
    };

    systemd.user.services.keepassxc-umbriel = {
      Unit = {
        Description = "KeePassXC (Umbriel session)";
        PartOf = ["umbriel-session.target"];
        After = ["umbriel.service"];
      };
      # Through a login shell for PATH: the KeePassXC on PATH is the one niri
      # starts (lgo-keepassxc.nix may wrap it), not necessarily pkgs.keepassxc.
      Service.ExecStart = "${pkgs.bash}/bin/bash -lc 'exec keepassxc --minimized'";
      Install.WantedBy = ["umbriel-session.target"];
    };
  };
}
