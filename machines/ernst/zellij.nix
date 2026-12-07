# zellij for everyone on ernst (root, admin, go): lgo's config, system-wide.
# zellij only reads ~/.config/zellij unless ZELLIJ_CONFIG_DIR says otherwise,
# so that points here. Panes run zsh with the system starship prompt (login
# shells stay as they are: root's bash is what clan drives); Alt+e opens a
# plain nvim (below), Alt+f yazi.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  dir = "/etc/zellij";
  zellijCfg = import ../../modules/shell/zellij.nix {
    inherit lib pkgs;
    inherit (inputs) zjstatus;
    colors = config.lib.stylix.colors;
    pluginDir = "${dir}/plugins";
    shell = "zsh";
    editor = "nvim";
    fileManager = "yazi";
  };
in {
  environment.systemPackages = [pkgs.zellij pkgs.yazi];

  # A minimal Neovim: nixpkgs' plain build, no plugins; also EDITOR, vi, vim.
  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
  };
  environment.variables.ZELLIJ_CONFIG_DIR = dir;

  environment.etc =
    {
      "zellij/config.kdl".text = zellijCfg.config;
      "zellij/layouts/default.kdl".text = zellijCfg.layout;
    }
    // lib.mapAttrs' (name: src: lib.nameValuePair "zellij/plugins/${name}" {source = src;}) zellijCfg.plugins;

  # Pre-grant the bar's plugin permissions per user (a blank bar otherwise).
  # Append-if-absent: zellij owns the file and rewrites it itself.
  system.activationScripts.zellijPluginPermissions = lib.stringAfter ["users"] ''
    for home in /root /home/admin /home/go; do
      [ -d "$home" ] || continue
      owner=$(stat -c %U:%G "$home")
      perms="$home/.cache/zellij/permissions.kdl"
      install -d -o "''${owner%:*}" -g "''${owner#*:}" "$home/.cache" "$home/.cache/zellij"
      touch "$perms"; chown "$owner" "$perms"
      grep -qF '"${dir}/plugins/' "$perms" || cat ${pkgs.writeText "zellij-permissions.kdl" zellijCfg.permissions} >> "$perms"
    done
  '';
}
