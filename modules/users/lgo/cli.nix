# lgo's command line: modern replacements for the classic tools.
#
# nushell is the login shell and keeps its own structured builtins (ls, du,
# ps, open…); the replacements below are aliased only where they do not
# shadow one of those. zsh is the POSIX fallback, with starship
# (../../shell/starship-hm.nix), autosuggestions and syntax highlighting.
#
#   cat  → bat         du   → dust, ncdu     top  → btm (bottom)
#   find → fd          grep → rg            ls   → eza (zsh; nu keeps `ls`)
#   cd   → z (zoxide)  diff → delta (git, jj) man → tldr (tealdeer)
#   dig  → drill       pretty-print → rich (rich-cli)
#   Ctrl+R → atuin where it is set up (@clanarchy/atuin); fzf for Ctrl+T/pipes
#
# GNU coreutils/findutils/diffutils are shadowed by uutils (Rust) in lgo's
# PATH. System services keep GNU: their units name pkgs.coreutils paths.
{
  lib,
  pkgs,
  ...
}: let
  # 0.11.0's exec tests cannot find their helper binary on the 2026-12-28
  # nixpkgs, so the build fails. nixpkgs fixed it with this test-only patch
  # (37333310, 2026-12-29). Applied only while upstream carries no patches,
  # so the next flake update that brings the fix drops it on its own.
  uutils-findutils = pkgs.uutils-findutils.overrideAttrs (o: {
    patches =
      (o.patches or [])
      ++ lib.optional ((o.patches or []) == []) (pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/NixOS/nixpkgs/37333310f8a97246a96f5816f2a2735f89183640/pkgs/by-name/uu/uutils-findutils/fix-testing-commandline-path.diff";
        hash = "sha256-ncpG5to4Ostk6t2yb/rjPtWZ+kO0qdDAsTwG6hIjoxw=";
      });
  });
in {
  home.packages = with pkgs; [
    uutils-coreutils-noprefix
    uutils-findutils
    uutils-diffutils # uutils sed stays out until it matures (0.3)
    dust
    ncdu
    fd
    ripgrep
    ldns # drill
    rich-cli
    jjui # jj TUI: log, rebase/squash/split by keyboard
  ];

  programs.bat.enable = true;
  programs.bottom.enable = true;
  programs.zoxide = {
    enable = true;
    enableNushellIntegration = true;
    enableZshIntegration = true;
  };
  programs.eza = {
    enable = true;
    enableZshIntegration = true;
    enableNushellIntegration = false; # nu's structured `ls` stays
    git = true;
    icons = "auto";
  };
  programs.tealdeer = {
    enable = true;
    settings.updates.auto_update = true;
  };
  programs.fzf = {
    enable = true;
    enableZshIntegration = true;
    enableNushellIntegration = false; # Ctrl+R is atuin's; use fzf in pipes
    historyWidget.command = ""; # atuin owns Ctrl+R in zsh too
  };

  # delta for git and jj diffs.
  programs.delta = {
    enable = true;
    enableGitIntegration = true;
    options.navigate = true;
  };
  programs.jujutsu.settings = {
    ui = {
      pager = "delta";
      diff-formatter = ":git";
    };
    # `jj tug`: after `jj new`, move the nearest bookmark up to @-.
    aliases.tug = ["bookmark" "move" "--from" "heads(::@- & bookmarks())" "--to" "@-"];
  };

  # Aliases where the classic name has no nu builtin behind it.
  programs.nushell.shellAliases = {
    cat = "bat --paging=never --style=plain";
    top = "btm";
    dig = "drill";
  };

  programs.zsh = {
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;
    shellAliases = {
      cat = "bat --paging=never --style=plain";
      du = "dust";
      top = "btm";
      dig = "drill";
    };
  };
}
