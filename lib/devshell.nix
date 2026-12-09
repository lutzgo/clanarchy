# devShell commands as executables, so they work from nushell via direnv.
# Deployment is not here: it is `clan machines update <machine>` (AGENTS.md §2).
{pkgs}: let
  # Run from the repo root.
  inRoot = ''cd "$(git rev-parse --show-toplevel)"'';

  cmd = name: runtimeInputs: text:
    pkgs.writeShellApplication {inherit name runtimeInputs text;};
in {
  # check [machine…]: the gate before a deploy; CI runs the same script.
  check = cmd "check" [pkgs.git] ''
    ${inRoot}
    exec bash scripts/check.sh "$@"
  '';

  # The round of findings after a deploy. post-deploy <machine>
  post-deploy = cmd "post-deploy" [pkgs.git] ''
    ${inRoot}
    exec bash scripts/post-deploy-check.sh "$@"
  '';

  # fmt <path…>: alejandra. Refuses without paths.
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

  # docs serve | docs build: local preview with mkdocs. CI's output is authoritative.
  docs = cmd "docs" [pkgs.git (pkgs.python3.withPackages (ps: [ps.mkdocs-material]))] ''
    ${inRoot}
    exec mkdocs "$@"
  '';

  # push [remote] [branch]: git push with gh's credential helper passed explicitly.
  push = cmd "push" [pkgs.git pkgs.gh] ''
    exec git -c "credential.https://github.com.helper=!gh auth git-credential" \
      push "''${1:-origin}" "''${2:-main}"
  '';

  # unlock [machine|host]: answer a LUKS prompt in the initrd. Uses the ssh alias
  # <machine>-initrd (port 2222, own host key) from modules/users/lgo.nix; default ernst.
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
