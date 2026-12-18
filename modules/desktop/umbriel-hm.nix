# Home Manager side of the Umbriel desktop (modules/desktop/umbriel.nix).
#
# Writes ~/.config/umbriel/config.toml from Nix and validates it at BUILD
# time with `umbriel config validate`, the way Noctalia's own config is
# checked. Umbriel reloads the file on save; HM replacing the symlink counts.
#
# One base, two flavours, chosen PER USER (`clanarchy.umbriel.flavour`, set
# in the user modules):
#
#   keyboard   lgo. Scrolling columns, niri's binds (H/L columns, J/K
#              workspaces), no dock. A lone window takes the full width, the
#              second makes both half (autotile). On a convertible the
#              touchscreen gets edge swipes. lgo's look (`lgoLook`, below).
#   mouse      sabine, sgo. Stacking: windows open maximized with title bars, Super opens
#              the launcher, Alt+Tab cycles; workspace 9 scrolls with
#              autotile (one window full width, two at half). Dock on an
#              empty workspace, 4-finger swipe up on the touchpad shows it.
#
# (A third, `touch`, was birte's Desktop Mode and ernst's TV desktop until
# both moved to Plasma Bigscreen, 2026-12.)
#
# What Umbriel and Noctalia do not do yet is done by small helpers in
# modules/desktop/umbriel/ — see docs/guides/umbriel-wishlist.md.
{
  pkgs,
  config,
  lib,
  osConfig,
  ...
}: let
  # The machine's options (enable, display, outputs, pointer, fprintd) with
  # this user's on top (flavour, look, autostarts): one view for the code
  # below, which reads both.
  ucfg = osConfig.clanarchy.desktop.umbriel // config.clanarchy.umbriel;
  flavour = ucfg.flavour;
  isKeyboard = flavour == "keyboard";
  isMouse = flavour == "mouse";

  umbriel = osConfig.programs.umbriel.package;
  umbrielBin = "${umbriel}/bin/umbriel";
  noctaliaPkg = config.programs.noctalia.package;
  noctalia = lib.getExe noctaliaPkg;
  c = config.lib.stylix.colors;

  conv = osConfig.clanarchy.hardware.convertible;
  isConvertible = (osConfig.clanarchy.hardware ? convertible) && conv.enable;
  rotate = isConvertible && conv.autoRotate.enable;
  rotateOutput = conv.autoRotate.output;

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

  # ── Helpers (modules/desktop/umbriel/) ─────────────────────────────────
  python = pkgs.python3;
  assist = pkgs.writeShellScriptBin "umbriel-assist" ''
    export UMBRIEL=${umbrielBin} NOCTALIA=${noctalia}
    exec ${python}/bin/python3 ${./umbriel/assist.py} "$@"
  '';
  # The swipe-up reveal: the dock, and on the touch flavour (whose bar hides
  # too) the bar.
  reveal = "${assist}/bin/umbriel-assist reveal";
  oskToggle = "${pkgs.procps}/bin/pkill -RTMIN -x wvkbd-mobintl || exec ${pkgs.systemd}/bin/systemctl --user start osk-wvkbd.service";

  # Who has a dock to reveal (and a bar that hides).
  hasDock = isMouse;

  # Touchscreen gestures — lisgd on the first touchscreen. On a convertible
  # the orientation follows umbriel-autorotate, which records it and restarts
  # this unit (lisgd takes it as a start-up flag).
  touchGestures = isConvertible;
  gestures = pkgs.writeShellScript "umbriel-gestures" ''
    dev=
    for e in /dev/input/event*; do
      if ${pkgs.systemd}/bin/udevadm info -q property -n "$e" 2>/dev/null |
        ${pkgs.gnugrep}/bin/grep -qx 'ID_INPUT_TOUCHSCREEN=1'; then
        dev=$e
        break
      fi
    done
    if [ -z "$dev" ]; then
      echo "umbriel-gestures: no touchscreen found" >&2
      exit 0
    fi
    o=0
    case "$(cat "''${XDG_RUNTIME_DIR}/umbriel-orientation" 2>/dev/null)" in
      90) o=1 ;;
      180) o=2 ;;
      270) o=3 ;;
    esac
    exec ${pkgs.lisgd}/bin/lisgd -d "$dev" -o "$o" \
      -g "1,DU,B,*,R,${
      if hasDock
      then reveal
      else "${noctalia} msg panel-toggle launcher"
    }" \
      -g "2,DU,B,*,R,${oskToggle}" \
      -g "1,UD,T,*,R,${noctalia} msg panel-toggle control-center" \
      -g "1,RL,R,*,R,${umbrielBin} msg workspace-next" \
      -g "1,LR,L,*,R,${umbrielBin} msg workspace-previous" \
      -g "3,RL,*,*,R,${umbrielBin} msg window-focus-right" \
      -g "3,LR,*,*,R,${umbrielBin} msg window-focus-left" \
      -g "3,DU,*,*,R,${umbrielBin} msg overview-toggle"
  '';

  # Lid closed: take the external outputs off, so they do not keep a signal
  # through suspend and come back cleanly (what niri-hm.nix's lid handler did).
  lidScript = verb:
    pkgs.writeShellScript "umbriel-lid-${verb}" ''
      ${umbrielBin} outputs --json |
        ${pkgs.jq}/bin/jq -r '.[].name | select(. != "eDP-1")' |
        while read -r o; do ${umbrielBin} msg output-${verb} "$o"; done
    '';

  workspaceBinds = lib.listToAttrs (lib.concatMap (n: let
    i = toString n;
  in [
    (lib.nameValuePair "Mod+${i}" "workspace-switch ${i}")
    (lib.nameValuePair "Mod+Shift+${i}" "window-move-to-workspace ${i}")
  ]) (lib.range 1 9));

  # Every flavour: media keys through Noctalia for its OSD, usable while
  # locked; screenshots; the shortcuts-inhibit escape hatch.
  commonBinds =
    {
      "Print" = noct "screenshot-region";
      "Mod+Print" = noct "screenshot-fullscreen";
      "Mod+Shift+Escape" = {
        action = "shortcuts-inhibit-toggle";
        allow_when_inhibited = true;
        repeat = false;
      };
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
    // lib.optionalAttrs isConvertible {
      "Mod+O" = once "spawn sh -c '${oskToggle}'";
    };

  # ── Noctalia by keyboard: Mod+Alt ──────────────────────────────────────
  # Umbriel has no key modes, so the shell gets its own modifier layer.
  # Mod+Alt+Space lists EVERY panel (the launcher's `pan` provider, plugin
  # panels included): type, Enter. The rest open one panel directly, or flip
  # a toggle (Shift). Escape closes a panel. Panel ids are what
  # `noctalia msg panel-open <unknown>` lists.
  plugins = config.programs.noctalia.settings.plugins.enabled or [];
  pluginPanel = key: id: panel:
    lib.optionalAttrs (lib.elem id plugins) {${key} = once (noct "panel-toggle ${id}:${panel}");};
  cc = section: once (noct "panel-toggle control-center ${section}");
  noctaliaBinds =
    {
      "Mod+Alt+Space" = once (noct "panel-toggle launcher /pan");
      "Mod+Alt+C" = cc "home";
      "Mod+Alt+N" = cc "notifications";
      "Mod+Alt+A" = cc "audio";
      "Mod+Alt+W" = cc "network";
      "Mod+Alt+B" = cc "bluetooth";
      "Mod+Alt+K" = cc "calendar";
      "Mod+Alt+M" = cc "media";
      "Mod+Alt+Y" = cc "system";
      "Mod+Alt+T" = once (noct "panel-toggle tray-drawer");
      "Mod+Alt+G" = once (noct "panel-toggle wallpaper");
      "Mod+Alt+Escape" = once (noct "panel-toggle session");

      # Toggles.
      "Mod+Alt+Shift+N" = once (noct "notification-dnd-toggle");
      "Mod+Alt+Shift+W" = once (noct "wifi-toggle");
      "Mod+Alt+Shift+B" = once (noct "bluetooth-toggle");
      "Mod+Alt+Shift+C" = once (noct "caffeine-toggle");
      "Mod+Alt+Shift+L" = once (noct "nightlight-force-toggle");
      "Mod+Alt+Shift+P" = once (noct "power-cycle");
      "Mod+Alt+Shift+H" = once (noct "bar-toggle");
      "Mod+Alt+Return" = once (noct "notification-invoke-latest");
    }
    # Bar plugins, each only while enabled in Noctalia's settings.
    // pluginPanel "Mod+Alt+S" "alexander/screen-toolkit" "panel"
    // pluginPanel "Mod+Alt+Q" "yocraft/qrcode" "panel"
    // pluginPanel "Mod+Alt+Shift+Q" "abuamar142/qr-share" "panel"
    // pluginPanel "Mod+Alt+U" "aristides/udiskie" "manager"
    // pluginPanel "Mod+Alt+O" "ayagmar/obs-control" "controls"
    // pluginPanel "Mod+Alt+I" "alexander/mimir" "chat"
    // pluginPanel "Mod+Alt+E" "weinguyen/opencode-companion" "panel"
    // pluginPanel "Mod+Alt+Slash" "soul/umbriel-keybinds" "panel"
    // pluginPanel "Mod+Alt+R" "vn1k/cursor" "manager"
    // pluginPanel "Mod+Alt+Shift+R" "h465855hgg/cursor-effects" "panel"
    // pluginPanel "Mod+Alt+H" "barrulus/umbriel-shaders" "shaders"
    // pluginPanel "Mod+Alt+D" "prponkshe/umbriel-displays" "panel"
    // pluginPanel "Mod+Alt+X" "noctalia/umbriel-companion" "panel"
    // pluginPanel "Mod+Alt+Tab" "johnnyp0t/niri-workspace-stack" "navigator";

  # niri's binds, where Umbriel has the action.
  keyboardBinds =
    noctaliaBinds
    // {
      "Mod+Return" = once (run "foot");
      "Mod+Shift+Return" = once (run "foot -T scratch");
      # Scratchpads (`scratchpads` above): Mod+I a terminal, Mod+N nvim,
      # Mod+/ the key cheatsheet; each toggles, keeps its state, and
      # relaunches once closed. Mod+S is the general one for any window.
      "Mod+I" = once "scratchpad-toggle term";
      "Mod+N" = once "scratchpad-toggle nvim";
      "Mod+Slash" = once "scratchpad-toggle keys";
      "Mod+S" = once "scratchpad-toggle main";
      "Mod+Shift+S" = once "window-move-to-scratchpad main";
      "Mod+Ctrl+S" = once "window-restore-from-scratchpad main";
      "Mod+Space" = noct "panel-toggle launcher";
      "Mod+C" = noct "panel-toggle clipboard";
      "Mod+F" = once (run "foot -e yazi");
      "Mod+P" = once (run "keepassxc");

      # H/L columns, J/K workspaces.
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
      "Mod+Shift+E" = once "session-quit";
    };

  # The conventions a Windows/GNOME user brings along.
  mouseBinds = {
    "Mod" = noct "panel-toggle launcher";
    "Mod+Space" = noct "panel-toggle launcher";
    "Mod+Return" = once (run "foot");
    "Mod+E" = once (run "nautilus");
    "Mod+L" = once (noct "session lock");
    "Alt+Tab" = "window-focus-next";
    "Alt+Shift+Tab" = "window-focus-previous";
    "Mod+Tab" = once "overview-toggle";
    "Mod+Up" = once "window-toggle-maximize";
    "Mod+Down" = once "window-minimize";
    "Mod+Shift+Down" = once "window-restore-minimized";
    "Mod+Q" = once "window-close";
    "Alt+F4" = once "window-close";
    "Mod+F11" = once "window-toggle-fullscreen";
    "Ctrl+Alt+Left" = "workspace-previous";
    "Ctrl+Alt+Right" = "workspace-next";
    "Mod+Shift+E" = once "session-quit";
  };

  # A touch machine usually has no keyboard attached; these are for when it
  # does (the Deck's own buttons map onto a few of them via Steam Input).
  touchBinds = {
    "Mod" = noct "panel-toggle launcher";
    "Mod+Return" = once (run "foot");
    "Alt+Tab" = "window-focus-next";
    "Alt+Shift+Tab" = "window-focus-previous";
    "Mod+Tab" = once "overview-toggle";
    "Mod+Left" = "window-focus-left";
    "Mod+Right" = "window-focus-right";
    "Mod+Q" = once "window-close";
    "Alt+F4" = once "window-close";
    "Mod+F11" = once "window-toggle-fullscreen";
    "Mod+O" = once "spawn sh -c '${oskToggle}'";
  };

  noctaliaSurfaces = "^noctalia-(bar-[^\"]+|notification|dock|panel|attached-panel|osd|desktop-widget-[^\"]*)$";

  # The keyboard flavour's named scratchpads; foot with its own app id, so a
  # window rule files it into the right scratchpad at a fixed size.
  keysView = pkgs.writeShellScript "keys-cheatsheet" "exec ${pkgs.glow}/bin/glow -p ${../../CHEATSHEET.md}";
  scratchpads = [
    {
      name = "term";
      cmd = "foot --app-id=scratch-term";
      width = 1100;
      height = 700;
    }
    {
      name = "nvim";
      cmd = "foot --app-id=scratch-nvim -e nvim";
      width = 1500;
      height = 1000;
    }
    {
      name = "keys";
      cmd = "foot --app-id=scratch-keys -e ${keysView}";
      width = 1200;
      height = 950;
    }
  ];

  settings = {
    general = {
      # Noctalia and the helpers start as systemd units (below).
      autostart = [];
      xwayland = true;
      # Umbriel's keybind cheatsheet at every login; the launcher and
      # Noctalia's own help cover it.
      show_cheatsheet = false;
    };

    environment.NOCTALIA_PAM_SERVICE = "noctalia";

    # The Umbriel Shaders plugin writes its slots to this file next to
    # config.toml, which is read-only (Nix-built). Optional: absent is fine.
    include.optional.files = ["noctalia-shaders.toml"];

    output =
      lib.recursiveUpdate {
        "eDP-1" = {
          scale = ucfg.display.scale;
          # The laptop panels in this fleet are SDR.
          hdr = "off";
        };
      }
      ucfg.outputs;

    events = {
      lid_close = "${lidScript "disable"}";
      lid_open = "${lidScript "enable"}";
    };

    input = {
      # stylix.cursor, the fleet's one cursor setting (modules/stylix-base.nix).
      cursor = {
        theme = osConfig.stylix.cursor.name;
        inherit (osConfig.stylix.cursor) size;
      };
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
        # The ZSA Voyager registers a "Touchpad" and a mouse of its own and,
        # on jens, comes and goes with the dock; both touchpad dropouts in
        # the trial followed such a re-plug. niri never disabled the touchpad
        # for an external mouse either.
        disable_on_external_mouse = false;
      };
      mouse.sensitivity = ucfg.input.pointerSpeed;
      touch.map_to_output = "eDP-1";
      # Unmapped, the pen spans the whole layout, which a 90° rotation turns
      # sideways (jens, 2026-12-02).
      tablet.map_to_output = "eDP-1";
    };

    appearance = {
      corner_radius = ucfg.cornerRadius;
      border_width = 0;
      # Server-side title bars where the layout has them (mouse flavour),
      # rather than each app's own.
      prefer_no_csd = true;
      blur = {
        inherit (ucfg.blur) passes noise saturation;
        # Since 1.1.0 a client's ext_background_effect object overrides the
        # rules, and foot (+blur, blur=no) and some GTK 4 apps send an empty
        # region, which turns blur OFF under `blur = true`. The rules decide.
        client_requests = false;
      };
      shadow = {
        enabled = ucfg.shadow.enable;
        softness = ucfg.shadow.softness;
        offset_x = 0;
        offset_y = 0;
      };
      title_bar = {
        # Title bars only where windows float; the window_rule below turns
        # them on for the stacking layout.
        mode = "off";
        font = "sans 10";
        title_align = "center";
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
      shadow = ucfg.shadow.color;
      border = {
        focused = "#${c.base0D}ff";
        unfocused = "#${c.base02}ff";
        outer = "#${c.base01}ff";
      };
      title_bar = {
        background = "#${c.base01}ff";
        background_unfocused = "#${c.base00}ff";
        text = "#${c.base05}ff";
        text_unfocused = "#${c.base04}ff";
        close = "#${c.base08}ff";
        maximize = "#${c.base0B}ff";
        minimize = "#${c.base0A}ff";
      };
    };

    layout = {
      mode =
        if isMouse
        then "stacking"
        else "scrolling";
      gap = ucfg.gaps;
      extent_presets = [0.333 0.5 0.667];
      scrolling.default_extent_fraction = 0.5;
      # Floating windows dragged to an edge snap to a half or a quarter.
      stacking.drop_zones = true;
    };

    workspace = lib.optionals isMouse [
      {
        index = 9;
        layout.mode = "scrolling";
      }
    ];

    # The top-left hot corner sits where a maximized window's controls are.
    hot_corners.top_left.enabled = false;

    # Defining [keybinds] replaces Umbriel's built-in set, so this is the
    # whole list.
    keybinds =
      commonBinds
      // (
        if isKeyboard
        then keyboardBinds
        else if isMouse
        then mouseBinds
        else touchBinds
      );

    # `main`: the general scratchpad (Mod+S), for any window moved there.
    scratchpad = lib.optionals isKeyboard ([{name = "main";}]
      ++ map (sp: {
        inherit (sp) name;
        spawn_when_empty = sp.cmd;
        hide_when_empty = true;
      })
      scratchpads);

    window_rule =
      lib.optionals isKeyboard (map (sp: {
          match.app_id = "^scratch-${sp.name}$";
          default_scratchpad = sp.name;
          default_floating = true;
          default_floating_size_px = {inherit (sp) width height;};
        })
        scratchpads)
      ++ [
        {blur = true;}
        {
          match.is_focused = true;
          opacity = ucfg.opacity.focused;
        }
        {
          match.is_focused = false;
          opacity = ucfg.opacity.unfocused;
        }
        {
          match.app_id = "^foot$";
          match.is_focused = true;
          opacity = ucfg.opacity.terminal;
        }
        {
          match.app_id = ucfg.opacity.opaqueApps ++ ucfg.opacity.extraOpaqueApps;
          match.is_focused = true;
          opacity = 1.0;
        }
      ]
      ++ lib.optionals isMouse [
        # Floating windows get title bars to drag, maximize and close by, and
        # open maximized — the first app fills the screen, as on labwc.
        # Dialogs keep their own size. The maximize rule matches on
        # is_dialog alone: `match.layout` is not known yet when a window maps,
        # so a layout-matched default_maximize never fired (headless test,
        # 2026-12-02); title_bar is applied later and matches fine. On
        # workspace 9 (scrolling) maximize means full width, which is what
        # autotile wants for a lone window anyway.
        {
          match.layout = "stacking";
          title_bar = "on";
        }
        {
          match.is_dialog = false;
          default_maximize = true;
        }
      ]
      ++ [
        # Scratch terminals and lazygit float at a working size.
        {
          match.title = "^scratch$";
          default_floating = true;
          default_maximize = false;
          default_floating_size_px = {
            width = 1000;
            height = 650;
          };
        }
        {
          match.app_id = "^foot$";
          match.title = "^lazygit$";
          default_floating = true;
          default_maximize = false;
          default_floating_size_px = {
            width = 1200;
            height = 800;
          };
        }
        {
          match.app_id = "^org\\.keepassxc\\.KeePassXC$";
          default_floating = true;
          default_maximize = false;
          default_floating_size_px = {
            width = 900;
            height = 650;
          };
        }
        # Nextcloud's window vanishes when tiled (seen under niri).
        {
          match.app_id = ["^nextcloud$" "^org\\.nextcloud\\.NEXTCLOUD$"];
          default_floating = true;
          default_maximize = false;
        }
        # Chromium full width. "chromium-browser" is the app id
        # ungoogled-chromium reports on Wayland.
        {
          match.app_id = ["^chromium-browser$" "^chromium$" "^org\\.chromium\\.Chromium$"];
          default_maximize = true;
        }
        {
          match.app_id = "^dev.noctalia.Noctalia$";
          default_floating = true;
          default_maximize = false;
          default_floating_size_px = {
            width = 1020;
            height = 900;
          };
        }
        {
          match.app_id = "^dev.noctalia.UmbrielSharePicker$";
          default_floating = true;
          default_maximize = false;
          default_floating_size_px = {
            width = 800;
            height = 600;
          };
        }
        {
          match.title = "^(Picture-in-Picture|Picture in picture)$";
          default_floating = true;
          default_maximize = false;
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
        match.namespace = noctaliaSurfaces;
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

  # lgo's shaders, from noctalia-dev/community-umbriel-shaders (pinned).
  # Each preset is an effect.toml next to its shader; including it by store
  # path makes it available, the tables below select it. The Shaders plugin
  # can still override slots through noctalia-shaders.toml (include above).
  communityShaders = pkgs.fetchFromGitHub {
    owner = "noctalia-dev";
    repo = "community-umbriel-shaders";
    rev = "f90bedc2accae4349425e15a5306454eef661f64"; # 2026-12-01
    hash = "sha256-SAyx5D+t+A4ACpFaghkqGODFdsIfeNWyOaGUYWZSQbM=";
  };
  lgoShaders = {
    include.files = map (e: "${communityShaders}/${e}/effect.toml") [
      "animation/reveal"
      "animation/focus-ring-pulse"
    ];
    effects = {
      # Own variants of two community presets, same shaders, our values.
      preset = {
        # Our own shader (umbriel/soft-glow.glsl): the community glow at
        # half the opacity, tighter, and a smaller square (96 → 28).
        cursor-glow = {
          kind = "cursor";
          shader = "${./umbriel/soft-glow.glsl}";
          palette = true;
          radius = 28;
        };
        # Brighter and wider than the preset (1.2 / 48 / 0.4), so it shows.
        # padding must contain the glow, hence larger too.
        border-pulse = {
          kind = "border";
          shader = "${communityShaders}/border/accent-pulse/shader.glsl";
          palette = true;
          padding = 72;
          speed = 1.0;
          light = {
            spread = 64;
            intensity = 2.4;
            threshold = 0.25;
          };
        };
      };
      border = "border-pulse";
      cursor = "cursor-glow";
    };
    # The presets' own values, except reveal: 250 ms instead of 400.
    animation = {
      enabled = true;
      windows_in = {
        enabled = true;
        effect = "reveal";
        duration_ms = 250;
        curve = "linear";
      };
      windows_out = {
        enabled = true;
        effect = "reveal";
        duration_ms = 250;
        curve = "linear";
      };
      border = {
        enabled = true;
        effect = "focus-ring-pulse";
        curve = "easeoutcubic";
        duration_ms = 300;
      };
    };
  };

  raw =
    (pkgs.formats.toml {}).generate "umbriel-config.toml"
    (lib.recursiveUpdate settings (lib.optionalAttrs config.clanarchy.umbriel.lgoLook lgoShaders));

  sessionUnit = extra: {
    Unit =
      {
        PartOf = ["umbriel-session.target"];
        After = ["umbriel.service"];
      }
      // extra;
    Install.WantedBy = ["umbriel-session.target"];
  };
in {
  imports = [./noctalia-hm.nix];

  # Per person: how the desktop is driven and how it looks. The user modules
  # set these (modules/users/lgo.nix, sabine.nix, sgo.nix); a machine tunes
  # them with home-manager.users.<name>.clanarchy.umbriel.* (jens: gaps).
  options.clanarchy.umbriel = let
    cfg = config.clanarchy.umbriel;
  in {
    flavour = lib.mkOption {
      type = lib.types.enum ["keyboard" "mouse"];
      default = "keyboard";
      description = ''
        How the desktop is driven. `keyboard`: scrolling columns and niri's
        binds, no dock. `mouse`: floating windows that open maximized, title
        bars, a dock on an empty workspace, workspace 9 tiling adaptively.
        `touch`: every window full-screen, dock and bar on an empty workspace,
        touchscreen edge swipes. See the header of modules/desktop/umbriel.nix.
      '';
    };

    keepassxc.enable =
      lib.mkEnableOption "KeePassXC, started minimized with the session"
      // {default = cfg.flavour == "keyboard";};

    nextcloud.enable =
      lib.mkEnableOption "the Nextcloud desktop sync client, started with the session"
      // {default = cfg.flavour == "keyboard";};

    lgoLook = lib.mkEnableOption ''
      lgo's look: glow, blur, corners and translucency (the preset in this
      file's config), the base09 accent in Noctalia's Stylix palette, and
      ghostty beside foot. Set by modules/users/lgo.nix'';

    autotile.enable =
      lib.mkEnableOption ''
        umbriel-autotile on every scrolling workspace: a lone window takes the
        full width, the second makes both half-width (modules/desktop/umbriel/
        assist.py). On for the keyboard flavour and the mouse flavour's
        workspace 9''
      // {default = true;};

    # ── Look ────────────────────────────────────────────────────────────────
    # The subset of niri's look options that Umbriel can express, under the
    # same names; the lgoLook preset below sets lgo's values.
    gaps = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 16;
      description = "Gap between windows, and between windows and the screen edge, in logical pixels.";
    };

    cornerRadius = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 8;
      description = "Rounded-corner radius for windows, in logical pixels. 0 gives square corners.";
    };

    opacity = {
      focused = lib.mkOption {
        type = lib.types.float;
        default = 1.0;
        description = "Opacity of the focused window.";
      };
      unfocused = lib.mkOption {
        type = lib.types.float;
        default = 1.0;
        description = "Opacity of unfocused windows. The gap between this and `focused` is the inactive dim; equal values remove it.";
      };
      terminal = lib.mkOption {
        type = lib.types.float;
        default = 1.0;
        description = "Opacity of a focused foot terminal, overriding `focused` for it alone.";
      };
      opaqueApps = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          "^chromium-browser$"
          "^org\\.chromium\\.Chromium$"
          "^chromium$"
          "^google-chrome$"
          "^microsoft-edge$"
          "^org\\.gimp\\.GIMP$"
          "^gimp$"
          "^libreoffice"
          "^soffice$"
          "^org\\.darktable\\.darktable$"
          "^darktable$"
          "^krita$"
          "^com\\.obsproject\\.Studio$"
          "^com\\.github\\.xournalpp\\.xournalpp$"
          "^org\\.inkscape\\.Inkscape$"
        ];
        description = "app-id regexes held at full opacity while focused — apps that draw their own canvas and become unreadable when translucent. Check an app's id with `umbriel windows`. Setting this replaces the list; use `extraOpaqueApps` to add to it.";
      };
      extraOpaqueApps = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["^Element$"];
        description = "app-id regexes appended to `opaqueApps`.";
      };
    };

    blur = {
      passes = lib.mkOption {
        type = lib.types.ints.between 1 10;
        default = 3;
        description = "Number of blur passes behind translucent windows and Noctalia surfaces.";
      };
      noise = lib.mkOption {
        type = lib.types.float;
        default = 0.02;
        description = "Film grain mixed into the blurred backdrop, 0.0 to 1.0.";
      };
      saturation = lib.mkOption {
        type = lib.types.float;
        default = 1.5;
        description = "Saturation of the blurred backdrop; above 1.0 compensates for the wash-out of averaging.";
      };
    };

    shadow = {
      enable = lib.mkEnableOption "drop shadows behind windows";
      softness = lib.mkOption {
        type = lib.types.ints.unsigned;
        default = 30;
        description = "Blur radius of the shadow, in logical pixels.";
      };
      color = lib.mkOption {
        type = lib.types.str;
        default = "#00000070";
        description = "Shadow colour as #RRGGBBAA; the alpha is its strength.";
      };
    };
  };

  config = lib.mkMerge [
    # lgo's look: an accent-coloured glow instead of a drop shadow (base0D at
    # alpha 0x50, no offset), stronger blur, 10px corners, translucent
    # windows — and the base09 accent in Noctalia. At mkDefault, so a machine
    # or the user can still tune any one of them. (modules/desktop/
    # look-lgo.nix until 2026-12, when the look became per user.)
    (lib.mkIf config.clanarchy.umbriel.lgoLook {
      clanarchy.umbriel = {
        shadow = {
          enable = lib.mkDefault true;
          softness = lib.mkDefault 15;
          color = lib.mkDefault "#${c.base0D}50";
        };
        blur = {
          passes = lib.mkDefault 5;
          noise = lib.mkDefault 0.0;
          saturation = lib.mkDefault 1.5;
        };
        cornerRadius = lib.mkDefault 10;
        opacity = {
          focused = lib.mkDefault 0.75;
          unfocused = lib.mkDefault 0.65;
          terminal = lib.mkDefault 0.75;
        };
      };
    })
    (lib.mkIf (osConfig.clanarchy.desktop ? umbriel && osConfig.clanarchy.desktop.umbriel.enable) {
      xdg.configFile."umbriel/config.toml".source = pkgs.runCommand "umbriel-config.toml" {} ''
        export HOME=$TMPDIR XDG_CONFIG_HOME=$TMPDIR/cfg
        ${umbrielBin} config validate -c ${raw}
        cp ${raw} $out
      '';

      home.packages = [assist];

      # Noctalia: started by the session target rather than by the compositor.
      systemd.user.services.noctalia-umbriel = lib.recursiveUpdate (sessionUnit {Description = "Noctalia shell";}) {
        Service = {
          ExecStart = noctalia;
          Restart = "on-failure";
          RestartSec = 2;
        };
      };

      systemd.user.services.keepassxc-umbriel = lib.mkIf ucfg.keepassxc.enable (
        lib.recursiveUpdate (sessionUnit {Description = "KeePassXC";}) {
          # Through a login shell for PATH: the KeePassXC on PATH may be a
          # wrapper (lgo-keepassxc.nix), not pkgs.keepassxc.
          Service.ExecStart = "${pkgs.bash}/bin/bash -lc 'exec keepassxc --minimized'";
        }
      );

      # Ends a swipe-up reveal at the next focus change; adaptive tiling.
      systemd.user.services.umbriel-assist = lib.mkIf (hasDock || ucfg.autotile.enable) (
        lib.recursiveUpdate (sessionUnit {
          Description = "Swipe-up dock reveal and adaptive tiling (Umbriel)";
          After = ["umbriel.service" "noctalia-umbriel.service"];
        }) {
          Service = {
            ExecStart = lib.concatStringsSep " " (
              ["${assist}/bin/umbriel-assist"]
              ++ lib.optional ucfg.autotile.enable "--autotile"
            );
            Restart = "on-failure";
            RestartSec = 2;
          };
        }
      );

      systemd.user.services.umbriel-gestures = lib.mkIf touchGestures (
        lib.recursiveUpdate (sessionUnit {Description = "Touchscreen edge swipes (lisgd)";}) {
          Service = {
            ExecStart = "${gestures}";
            Restart = "on-failure";
            RestartSec = 2;
          };
        }
      );

      # Touchpad: a 4-finger swipe up shows the dock (3 fingers are Umbriel's
      # own workspace swipe).
      xdg.configFile."libinput-gestures.conf" = lib.mkIf isMouse {
        text = ''
          gesture swipe up 4 ${reveal}
        '';
      };
      systemd.user.services.umbriel-touchpad-gestures = lib.mkIf isMouse (
        lib.recursiveUpdate (sessionUnit {Description = "Touchpad swipes (libinput-gestures)";}) {
          Service = {
            ExecStart = "${pkgs.libinput-gestures}/bin/libinput-gestures";
            Restart = "on-failure";
            RestartSec = 5;
          };
        }
      );

      # Auto-rotation. Umbriel has no sensor integration, but its output
      # transform can be set at runtime (`umbriel config set`, an override that
      # lasts until the compositor exits). monitor-sensor (iio-sensor-proxy)
      # prints the initial orientation and every change. stdbuf: its stdout is a
      # pipe here, and block buffering would delay every rotation. The
      # orientation is also recorded for umbriel-gestures, which is restarted
      # to turn its swipe directions with the screen.
      systemd.user.services.umbriel-autorotate = lib.mkIf rotate (
        lib.recursiveUpdate (sessionUnit {Description = "Rotate eDP with the accelerometer";}) {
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
                  # Parsed as TOML: a bare 90 is an integer and a bare normal is
                  # invalid; the option wants a string ("90", "normal").
                  ${umbrielBin} config set output.${rotateOutput}.transform "\"$t\"" ||
                    echo "umbriel-autorotate: could not set $t" >&2
                  echo "$t" > "$XDG_RUNTIME_DIR/umbriel-orientation"
                  ${pkgs.systemd}/bin/systemctl --user try-restart umbriel-gestures.service
                done
            ''}";
            Restart = "on-failure";
            RestartSec = 2;
          };
        }
      );
    })
  ];
}
