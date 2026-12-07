# Commands for the devShell, as real executables on PATH.
#
# They used to be bash functions sourced from the shellHook. direnv exports
# environment variables, not functions, so in nushell (lgo's login shell)
# `check`, `fmt` and friends simply did not exist. Executables work from any
# shell, with direnv or `nix develop`.
#
# Deployment is deliberately NOT here: it is `clan machines update <machine>`,
# typed directly (AGENTS.md §2).
{pkgs}: let
  # Run from the repo root, wherever in the tree the command was typed.
  # jj keeps .git colocated, so git finds the root.
  inRoot = ''cd "$(git rev-parse --show-toplevel)"'';

  cmd = name: runtimeInputs: text:
    pkgs.writeShellApplication {inherit name runtimeInputs text;};
in {
  # The gate before a deploy; the same script CI runs.
  # check [machine…]
  check = cmd "check" [pkgs.git] ''
    ${inRoot}
    exec bash scripts/check.sh "$@"
  '';

  # The round of findings after a deploy. post-deploy <machine>
  post-deploy = cmd "post-deploy" [pkgs.git] ''
    ${inRoot}
    exec bash scripts/post-deploy-check.sh "$@"
  '';

  # alejandra over the given paths. With no paths it refuses: the repo-wide
  # pass is its own change (docs/guides/formatting.md).
  fmt = cmd "fmt" [pkgs.alejandra] ''
    if [ "$#" -eq 0 ]; then
      echo "fmt: pass a path. The repo-wide pass is its own change (docs/guides/formatting.md)." >&2
      echo "     To do it anyway: alejandra ." >&2
      exit 1
    fi
    exec alejandra "$@"
  '';

  # What fmt would change, without changing it. fmt-check [path…]
  fmt-check = cmd "fmt-check" [pkgs.alejandra] ''
    if [ "$#" -eq 0 ]; then set -- .; fi
    exec alejandra --check "$@"
  '';

  # Option reference into docs/reference/*.md.
  gendocs = cmd "gendocs" [pkgs.git pkgs.python3] ''
    ${inRoot}
    exec python3 scripts/gen-options.py "$@"
  '';

  # Local docs preview with mkdocs (CI publishes with properdocs, which is not
  # in nixpkgs; treat CI's output as authoritative). docs serve | docs build
  # mkdocs and its theme in one Python env: the theme alone ships no binary.
  docs = cmd "docs" [pkgs.git (pkgs.python3.withPackages (ps: [ps.mkdocs-material]))] ''
    ${inRoot}
    exec mkdocs "$@"
  '';

  # git push with gh's credential helper passed explicitly, so it works where
  # the home-manager gh integration is not active. The token never appears in
  # argv or a URL. jj needs no counterpart: `jj git push` spawns git, which
  # picks up the same helper. push [remote] [branch]
  push = cmd "push" [pkgs.git pkgs.gh] ''
    exec git -c "credential.https://github.com.helper=!gh auth git-credential" \
      push "''${1:-origin}" "''${2:-main}"
  '';

  # Answer a LUKS prompt in a machine's initrd as soon as its sshd is up.
  #   unlock              ernst
  #   unlock <machine>    ssh alias <machine>-initrd (lgo's ssh config)
  #   unlock <host>       anything with -initrd, @, : or . is used as given
  #
  # Use the alias, not a bare address: it carries Port 2222 and the initrd's
  # HostKeyAlias. Port 22 has nothing listening in stage 1. A new machine
  # needs an `<machine>-initrd` block in modules/users/lgo.nix.
  unlock = cmd "unlock" [pkgs.openssh pkgs.coreutils] ''
    target="''${1:-ernst}"
    case "$target" in
      *-initrd | *@* | *:* | *.*) host="$target" ;;
      *) host="$target-initrd" ;;
    esac
    echo "unlock: polling $host until its initrd answers (Ctrl-C to stop)" >&2
    until ssh -tt -o ConnectTimeout=2 "$host" systemd-tty-ask-password-agent --query; do
      sleep 1
    done
  '';
}
