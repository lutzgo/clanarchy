# The prompt for accounts without their own (root, admin): the same
# ./starship.toml everyone uses, user•host bubble included. bash (root's login shell,
# which clan and nixos-rebuild drive with bash syntax) and zsh. A user with
# ~/.config/starship.toml (lgo, sabine: home-manager) keeps their own: the
# NixOS module only sets STARSHIP_CONFIG when that file is absent.
{lib, ...}: {
  programs.zsh.enable = true;
  programs.starship = {
    enable = true;
    settings = lib.importTOML ./starship.toml;
  };
}
