# The prompt for accounts without their own (root, admin): the same
# ./starship.toml everyone uses, user•host bubble included. bash (root's login shell,
# which clan and nixos-rebuild drive with bash syntax) and zsh. A user with
# ~/.config/starship.toml (lgo, sabine: home-manager) keeps their own: the
# NixOS module only sets STARSHIP_CONFIG when that file is absent.
{lib, ...}: {
  programs.zsh.enable = true;

  # root: zsh for interactive logins, bash for everything else. root's LOGIN
  # shell stays bash because clan and nixos-rebuild send bash syntax over ssh
  # (`ssh root@host "…"` is non-interactive and never reads this). Only the
  # outermost interactive bash switches, so a deliberate `bash` stays bash;
  # NO_ZSH=1 skips it.
  programs.bash.interactiveShellInit = lib.mkAfter ''
    if [ "$(id -u)" = 0 ] && [ -z "''${ZSH_VERSION:-}" ] && [ -z "''${NO_ZSH:-}" ] \
      && [ "''${SHLVL:-1}" -le 1 ] && command -v zsh >/dev/null; then
      exec zsh -l
    fi
  '';
  programs.starship = {
    enable = true;
    settings = lib.importTOML ./starship.toml;
  };
}
