# Zellij, rendered once for everyone who gets it: lgo (home-manager,
# modules/users/lgo.nix) and, on ernst, root/admin/go (system-wide in
# /etc/zellij, machines/ernst/zellij.nix).
#
# Locked by default; the autolock plugin locks while nvim, yazi, fzf & co run;
# pane focus (Alt+h/j/k/l, Alt+Tab) and tabs (Alt+1-9) work in locked mode
# too; Alt+g unlocks. The zjstatus bar at the bottom, coloured by Stylix.
{
  lib,
  pkgs,
  zjstatus, # the zjstatus flake input
  colors, # config.lib.stylix.colors
  pluginDir, # where the .wasm files are linked; also their permission key
  shell ? "nu", # null: the user's login shell
  editor ? "nvim",
  fileManager ? "yazi", # null: no Alt+f
}: let
  c = colors;

  plugins = {
    "zjstatus.wasm" = "${zjstatus.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/zjstatus.wasm";
    # Alt+/: a floating, searchable list of the live zellij keybindings.
    "zellij_forgot.wasm" = pkgs.fetchurl {
      url = "https://github.com/karimould/zellij-forgot/releases/download/0.4.2/zellij_forgot.wasm";
      hash = "sha256-MRlBRVGdvcEoaFtFb5cDdDePoZ/J2nQvvkoyG6zkSds=";
    };
    "zellij-autolock.wasm" = pkgs.fetchurl {
      url = "https://github.com/fresh2dev/zellij-autolock/releases/download/0.2.2/zellij-autolock.wasm";
      sha256 = "194fgd421w2j77jbpnq994y2ma03qzdlz932cxfhfznrpw3mdjb9";
    };
  };

  shellLine = lib.optionalString (shell != null) ''default_shell "${shell}"'';
  # Alt+i: a floating pane with the shell (bash where `shell` is null).
  helpBind = ''bind "Alt /" { LaunchOrFocusPlugin "file:${pluginDir}/zellij_forgot.wasm" { floating true; "LOAD_ZELLIJ_BINDINGS" "true"; }; }'';
  floatingBind = ''bind "Alt i" { Run "${
      if shell != null
      then shell
      else "bash"
    }" { floating true; close_on_exit true; }; }'';
  fileManagerBind = lib.optionalString (fileManager != null) ''bind "Alt f" { Run "${fileManager}" { close_on_exit true; direction "Right"; }; }'';

  # The powerline caps are \u escapes: Private Use Area code points have been
  # silently dropped by a rewrite before (a bar of stray spaces).
  plGlyph = code: builtins.fromJSON ''"\u${code}"'';
  capL = plGlyph "e0b6";
  capR = plGlyph "e0b4";
  # One capsule per widget; `$name` are zjstatus colour variables declared as
  # color_<name> in the layout, so a theme change rewrites six values.
  capsule = colour: text: "#[fg=${colour},bg=$bg]${capL}#[fg=$bg,bg=${colour},bold] ${text} #[fg=${colour},bg=$bg]${capR}";
in {
  inherit plugins;

  # zjstatus needs exactly these three; zellij treats a subset as not granted
  # and the bar stays blank. Grants are keyed by plugin path.
  permissions = lib.concatMapStrings (name: ''
    "${pluginDir}/${name}" {
        RunCommands
        ChangeApplicationState
        ReadApplicationState
    }
  '') (lib.attrNames plugins);

  config = ''
    default_mode "locked"
    ${shellLine}
    pane_frames true
    simplified_ui false
    mouse_hover_effects false
    session_serialization false
    show_release_notes false
    show_startup_tips false
    default_layout "default"

    ui {
        pane_frames {
            rounded_corners true
        }
    }

    plugins {
        autolock location="file:${pluginDir}/zellij-autolock.wasm" {
            is_enabled true
            triggers "nvim|vim|git|fzf|zoxide|yazi|lazyjj|lazygit|btm|less|man|atuin"
            reaction_seconds "0.3"
            print_to_log false
        }
        // zjstatus is ALSO declared here, not only in the layout, and that is
        // load-bearing rather than tidiness.  A plugin zellij knows about only
        // from a layout never gets an answerable permission prompt: the request
        // is raised against the layout's pane, which for the bar is
        // `size=1 borderless=true`, and there is no way to focus or answer it.
        // The plugin then sits un-granted forever and renders an empty bar while
        // every other signal looks healthy — the layout still lists the pane and
        // the server log still says `Loaded plugin '…/zjstatus.wasm'`.  Loading
        // is not granting.  Declaring it here makes zellij raise the request as a
        // normal floating prompt instead.  Upstream reached the same conclusion:
        // https://github.com/dj95/zjstatus/issues/212
        zjstatus location="file:${pluginDir}/zjstatus.wasm"
    }

    load_plugins {
        autolock
        zjstatus
    }

    themes {
        stylix {
            fg "#${c.base05}"
            bg "#${c.base00}"
            black "#${c.base00}"
            red "#${c.base08}"
            green "#${c.base0B}"
            yellow "#${c.base0A}"
            blue "#${c.base0D}"
            magenta "#${c.base0E}"
            cyan "#${c.base0C}"
            white "#${c.base05}"
            orange "#${c.base09}"
        }
    }
    theme "stylix"

    keybinds {
        locked clear-defaults=true {
            // Pane focus and tabs even while nvim/yazi have the keys:
            // neither binds Alt+h/j/k/l, Alt+Tab or Alt+digits.
            bind "Alt h" { MoveFocus "Left"; }
            bind "Alt j" { MoveFocus "Down"; }
            bind "Alt k" { MoveFocus "Up"; }
            bind "Alt l" { MoveFocus "Right"; }
            bind "Alt Tab" { FocusNextPane; }
            ${floatingBind}
            ${helpBind}
            bind "Alt 1" { GoToTab 1; }
            bind "Alt 2" { GoToTab 2; }
            bind "Alt 3" { GoToTab 3; }
            bind "Alt 4" { GoToTab 4; }
            bind "Alt 5" { GoToTab 5; }
            bind "Alt 6" { GoToTab 6; }
            bind "Alt 7" { GoToTab 7; }
            bind "Alt 8" { GoToTab 8; }
            bind "Alt 9" { GoToTab 9; }
            bind "Alt g" {
                MessagePlugin "autolock" { payload "enable"; };
                SwitchToMode "Normal";
            }
            bind "Alt z" {
                MessagePlugin "autolock" { payload "disable"; };
                SwitchToMode "Normal";
            }
        }

        normal clear-defaults=true {
            bind "Alt h" { MoveFocus "Left"; }
            bind "Alt j" { MoveFocus "Down"; }
            bind "Alt k" { MoveFocus "Up"; }
            bind "Alt l" { MoveFocus "Right"; }

            bind "Alt n"         { NewPane "Right"; }
            bind "Alt Shift n"   { NewPane "Down"; }
            bind "Alt x"         { CloseFocus; }
            bind "Alt Shift z"   { ToggleFocusFullscreen; }
            bind "Alt Tab"       { FocusNextPane; }
            ${floatingBind}
            ${helpBind}

            bind "Alt e" { Run "${editor}" "." { close_on_exit true; direction "Right"; }; }
            ${fileManagerBind}
            bind "Alt t" { NewPane "Right"; }

            bind "Alt 1" { GoToTab 1; }
            bind "Alt 2" { GoToTab 2; }
            bind "Alt 3" { GoToTab 3; }
            bind "Alt 4" { GoToTab 4; }
            bind "Alt 5" { GoToTab 5; }
            bind "Alt 6" { GoToTab 6; }
            bind "Alt 7" { GoToTab 7; }
            bind "Alt 8" { GoToTab 8; }
            bind "Alt 9" { GoToTab 9; }

            bind "Alt s" { SwitchToMode "Scroll"; }

            bind "Alt d" { Detach; }
            bind "Alt r" { SwitchToMode "RenameTab"; }

            bind "Enter" {
                WriteChars "\u{000D}";
                MessagePlugin "autolock" {};
            }

            bind "Alt g" {
                MessagePlugin "autolock" { payload "disable"; };
                SwitchToMode "Locked";
            }
        }

        scroll clear-defaults=true {
            bind "j"      { ScrollDown; }
            bind "k"      { ScrollUp; }
            bind "d"      { HalfPageScrollDown; }
            bind "u"      { HalfPageScrollUp; }
            bind "/"      { SwitchToMode "EnterSearch"; SearchInput 0; }
            bind "e"      { EditScrollback; SwitchToMode "Locked"; }
            bind "Esc"    { SwitchToMode "Normal"; }
            bind "Alt g"  { SwitchToMode "Locked"; }
        }

        entersearch clear-defaults=true {
            bind "Enter"  { SwitchToMode "Search"; }
            bind "Esc"    { SwitchToMode "Scroll"; }
        }

        search clear-defaults=true {
            bind "j"      { ScrollDown; }
            bind "k"      { ScrollUp; }
            bind "n"      { Search "down"; }
            bind "p"      { Search "up"; }
            bind "Esc"    { SwitchToMode "Scroll"; }
            bind "Alt g"  { SwitchToMode "Locked"; }
        }

        renametab clear-defaults=true {
            bind "Enter" { SwitchToMode "Normal"; }
            bind "Esc"   { UndoRenameTab; SwitchToMode "Normal"; }
        }
    }
  '';

  # The plugin `location` must match config.kdl's `plugins` block exactly.
  layout = ''
    layout {
        default_tab_template {
            children
            pane size=1 borderless=true {
                plugin location="file:${pluginDir}/zjstatus.wasm" {
                    // Palette, declared once.  Everything below refers to
                    // these by name; no hex appears in a format string.
                    color_bg      "#${c.base00}"
                    color_surface "#${c.base03}"
                    color_fg      "#${c.base05}"
                    color_accent  "#${c.base0D}"
                    color_ok      "#${c.base0B}"
                    color_warn    "#${c.base0A}"
                    color_alert   "#${c.base09}"
                    color_rename  "#${c.base0E}"

                    format_left   "{mode}${capsule "$accent" "{session}"}"
                    format_center "{tabs}"
                    format_right  "${capsule "$surface" "{datetime}"}"
                    format_space  "#[bg=$bg]"

                    // Must stay "false" while default_shell is nu.
                    // With one pane, "true" makes zjstatus drop the pane
                    // frame; the pane gains those rows/columns, nushell
                    // redraws its prompt on the resize, the redraw comes
                    // back as a pane update, and zjstatus toggles the
                    // frame again — an unbounded loop that pins the
                    // zellij server at >120% CPU, resizes the pane
                    // arrhythmically and starves input, so not even
                    // Alt+g gets through. Neither half does this alone:
                    // nu without zjstatus and zsh with it both idle at
                    // ~2%; nu + zjstatus + "true" measured 123%.
                    // Upstream has the same report, on a different OS
                    // and shell: dj95/zjstatus#258.
                    hide_frame_for_single_pane "false"
                    border_enabled "false"

                    mode_normal       "${capsule "$accent" "NORMAL"}"
                    mode_locked       "${capsule "$ok" "LOCKED"}"
                    mode_scroll       "${capsule "$warn" "SCROLL"}"
                    mode_search       "${capsule "$alert" "SEARCH"}"
                    mode_enter_search "${capsule "$alert" "SEARCH"}"
                    mode_rename_tab   "${capsule "$rename" "RENAME"}"

                    tab_normal "${capsule "$surface" "{index}  {name}"}"
                    tab_active "${capsule "$accent" "{index}  {name}"}"

                    datetime "{format}"
                    datetime_format "%H:%M"
                    datetime_timezone "Europe/Berlin"
                }
            }
        }
    }
  '';
}
