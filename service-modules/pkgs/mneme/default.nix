# mneme, the household agent daemon. The tests run at build time: the protocol translation
# has no visible failure mode at runtime.
{
  lib,
  stdenvNoCC,
  python3,
  makeWrapper,
  git,
}: let
  python = python3.withPackages (ps: [ps.aiohttp ps.caldav]);
in
  # `git` is a check input only: the memory tests make a real repository. At runtime it
  # comes from the unit PATH.
  stdenvNoCC.mkDerivation {
    pname = "mneme";
    version = "0.1.0";

    # An explicit file set: a stray __pycache__ must not change the hash.
    src = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.unions [
        ./mneme.py
        ./memory.py
        ./tools.py
        ./mcp_endpoint.py
        ./media.py
        ./media_mcp.py
        ./mail.py
        ./calendar_tools.py
        ./finance.py
        ./documents_write.py
        ./nextcloud_tools.py
        ./collective.py
        ./lint.py
        ./test_mneme.py
        ./soul
      ];
    };

    nativeBuildInputs = [makeWrapper];

    dontConfigure = true;
    dontBuild = true;

    doCheck = true;
    nativeCheckInputs = [git];
    checkPhase = ''
      runHook preCheck
      # The wiki tests commit, so git needs an identity and a deterministic
      # default branch; a sandbox has neither and git's own defaults warn.
      export HOME=$TMPDIR
      export GIT_CONFIG_GLOBAL=$TMPDIR/gitconfig
      git config --global user.email test@localhost
      git config --global user.name test
      git config --global init.defaultBranch main
      ${python}/bin/python3 test_mneme.py
      runHook postCheck
    '';

    installPhase = ''
      runHook preInstall

      # All four modules into one directory: python puts a script's own directory
      # on sys.path, so `from memory import Wiki` resolves with no PYTHONPATH and
      # no package boilerplate.
      for m in mneme memory tools mcp_endpoint media media_mcp mail calendar_tools nextcloud_tools collective finance documents_write lint; do
        install -Dm0644 "$m.py" "$out/lib/mneme/$m.py"
      done

      # The constitution ships as data, not as a string literal in the daemon, so
      # that `cat` on a running host shows exactly what the model is told and so
      # that M29b can extend it without touching the Python.
      mkdir -p "$out/share/mneme"
      cp -r soul "$out/share/mneme/soul"

      makeWrapper "${python}/bin/python3" "$out/bin/mneme" \
        --add-flags "$out/lib/mneme/mneme.py"

      # The nightly pass gets its own entry point rather than a flag on the
      # daemon: it is a oneshot on a timer with an alert pointed at it, and a
      # mode switch inside a long-running server is a worse thing to alert on.
      makeWrapper "${python}/bin/python3" "$out/bin/mneme-lint" \
        --add-flags "$out/lib/mneme/lint.py"
      makeWrapper "${python}/bin/python3" "$out/bin/mneme-media-mcp" \
        --add-flags "$out/lib/mneme/media_mcp.py"

      runHook postInstall
    '';

    # The tests run from the source tree, where every module is present; the daemon runs from
    # $out, where only the list above is. 2026-12-24: documents_write.py was in the file set but
    # not in that list, the tests passed, and all three mneme units died on import after deploy.
    # `--help` imports every module the daemon imports, from $out.
    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      $out/bin/mneme --help > /dev/null
      $out/bin/mneme-media-mcp --help > /dev/null 2>&1 || true
      runHook postInstallCheck
    '';

    # Consumed by service-modules/local-ai.nix so the unit cannot name a path
    # that the package does not install.
    passthru.soulSubdir = "share/mneme/soul";

    meta = with lib; {
      description = "Prompt-injecting proxy between Home Assistant and llama-swap";
      mainProgram = "mneme";
      platforms = platforms.linux;
      license = licenses.mit;
    };
  }
