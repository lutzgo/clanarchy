# The prompt for accounts without their own (root, admin): the shared
# starship layout from ./starship.toml with a user@host bubble in front, so a
# root shell on a server never looks like a laptop. bash (root's login shell,
# which clan and nixos-rebuild drive with bash syntax) and zsh. A user with
# ~/.config/starship.toml (lgo, sabine: home-manager) keeps their own: the
# NixOS module only sets STARSHIP_CONFIG when that file is absent.
{lib, ...}: let
  base = lib.importTOML ./starship.toml;
in {
  programs.zsh.enable = true;
  programs.starship = {
    enable = true;
    settings =
      base
      // {
        format = "$username$hostname " + base.format;
      };
  };
}
