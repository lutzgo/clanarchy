# nixpkgs overlays. Applied in two places, both needed: modules/base.nix
# (`nixpkgs.overlays`, every deployed machine) and clan.nix (`pkgsForSystem`, vars generators).
_final: prev: let
  # steamSafe: wrap binaries to unset the Steam Runtime's LD_LIBRARY_PATH/LD_PRELOAD, which
  # break every Nix binary launched from Gaming Mode. A no-op outside Steam.
  # symlinkJoin drops `meta`, so it is carried over (mainProgram, the unfree licence).
  steamSafe = pkg: binaries:
    (prev.symlinkJoin {
      name = "${pkg.pname or pkg.name}-steam-safe";
      paths = [pkg];
      nativeBuildInputs = [prev.makeWrapper];
      postBuild =
        prev.lib.concatMapStrings (b: ''
          if [ -e "$out/bin/${b}" ]; then
            wrapProgram "$out/bin/${b}" --unset LD_LIBRARY_PATH --unset LD_PRELOAD
          fi
        '')
        binaries;
    })
    // {
      inherit (pkg) meta;
      inherit (pkg) version;
    };
in {
  # wvkbd 0.21 binds wl_compositor v6 unconditionally; Umbriel offers 5 and the keyboard dies
  # at start. Bind min(offered, 6). Drop once upstream does.
  wvkbd = prev.wvkbd.overrideAttrs (oa: {
    postPatch =
      (oa.postPatch or "")
      + ''
        substituteInPlace main.c --replace-fail \
          '&wl_compositor_interface, 6)' \
          '&wl_compositor_interface, version < 6 ? version : 6)'
      '';
  });

  # Go 1.27's cgo refuses archives with LLVM bitcode; strip it (nixpkgs#594545).
  # Drop once that PR is in our nixpkgs.
  tantivy-go = prev.tantivy-go.overrideAttrs (oa: {
    nativeBuildInputs = (oa.nativeBuildInputs or []) ++ [prev.llvmPackages.llvm];
    postInstall =
      (oa.postInstall or "")
      + ''
        llvm-objcopy --remove-section=.llvmbc --remove-section=.llvmcmd $out/lib/libtantivy_go.a
      '';
  });

  # Privacy flags baked into the binary. `--extension-mime-request-handling` is required for
  # External Extensions (modules/users/lgo/browsers.nix). Override first, then steamSafe.
  ungoogled-chromium = steamSafe (prev.ungoogled-chromium.override {
    commandLineArgs = [
      "--no-pings"
      "--disable-search-engine-collection"
      "--extension-mime-request-handling=always-prompt-for-install"
    ];
  }) ["chromium" "chromium-browser"];

  # Chrome's desktop entry has an absolute Exec: a Steam shortcut made from it must be
  # re-pointed at /run/current-system/sw/bin/google-chrome-stable.
  google-chrome = steamSafe prev.google-chrome ["google-chrome-stable" "google-chrome"];

  eden = steamSafe prev.eden ["eden" "eden-cli" "eden-room"];

  # dumbpipe 0.39's `listen-tcp` breaks out of its accept loop when ONE incoming
  # connection fails `incoming.accept()`, so the iroh ssh listener
  # (clan-core/p2p-ssh-iroh) exits 0 about once a minute and is revived by
  # Restart=always: 429 times in 6 h on ernst (2026-12-24), every ssh through
  # the tunnel cut each time. Fixed upstream in 0.40.0 (dumbpipe #112: warn and
  # continue). Still iroh 1.x, so the laptops' 0.39 clients connect (tested).
  # Drop once nixpkgs has dumbpipe >= 0.40.
  dumbpipe = prev.dumbpipe.overrideAttrs (finalAttrs: _: {
    version = "0.40.4";
    src = prev.fetchFromGitHub {
      owner = "n0-computer";
      repo = "dumbpipe";
      tag = "v${finalAttrs.version}";
      hash = "sha256-M/+LF1ha3r63Ac+tOElNRsU38bX0B1fvAoOT15HSgRg=";
    };
    cargoHash = "sha256-Lr3rCmYH03o5r00XYOMa/TbEMWFOIl4yrspLq85SSoM=";
  });

  # DeACSM (ACSM Input plugin) loads libcrypto through oscrypto's ctypes.util.find_library,
  # which finds nothing on NixOS: the plugin fails to initialise with "libcrypto could not
  # be found". A symlinkJoin wrapper, so calibre itself stays a cache hit.
  calibre =
    (prev.symlinkJoin {
      name = "calibre-${prev.calibre.version}-libcrypto";
      paths = [prev.calibre];
      nativeBuildInputs = [prev.makeWrapper];
      postBuild = ''
        for b in "$out"/bin/*; do
          wrapProgram "$b" --prefix LD_LIBRARY_PATH : ${prev.lib.getLib prev.openssl}/lib
        done
      '';
    })
    // {
      inherit (prev.calibre) meta version;
    };

  # posthog (via open-webui → chromadb) is marked broken because of one failing test;
  # disable that test. The `broken` flag is lifted in clan.nix's pkgsForSystem.
  # `pythonPackagesExtensions`, because `python3.override` does not reach python3Packages.
  pythonPackagesExtensions =
    prev.pythonPackagesExtensions
    ++ [
      (_pyFinal: pyPrev: {
        posthog = pyPrev.posthog.overridePythonAttrs (old: {
          disabledTests =
            (old.disabledTests or [])
            ++ ["test_prepare_tool_result_delivers_into_call_tool_result_models"];
        });

        # mcp 2.3.0 renamed streamablehttp_client; open-webui still imports the old name and
        # fails to start. Alias it here; delete when open-webui catches up.
        mcp = pyPrev.mcp.overridePythonAttrs (old: {
          postPatch =
            (old.postPatch or "")
            + ''
              echo 'streamablehttp_client = streamable_http_client' \
                >> src/mcp/client/streamable_http.py
            '';
        });

        # open-webui and romm pull these in; their test suites fail against sqlalchemy 2.1
        # ("requested < 2.1.0") and fastapi 0.162 (span counts). Only the tests:
        # neither enables OpenTelemetry here. Drop once nixpkgs builds them.
        opentelemetry-instrumentation-sqlalchemy =
          pyPrev.opentelemetry-instrumentation-sqlalchemy.overridePythonAttrs {doCheck = false;};
        opentelemetry-instrumentation-fastapi =
          pyPrev.opentelemetry-instrumentation-fastapi.overridePythonAttrs {doCheck = false;};

        # chromadb (open-webui): its conftest writes item._nodeid, which pytest 9.2
        # removed, so collection dies with INTERNALERROR. Tests only; drop with the above.
        chromadb = pyPrev.chromadb.overridePythonAttrs {doCheck = false;};
      })
    ];

  # RomM 5.4.1's package.json pins engines {node: 24}, and npm enforces it (engine-strict),
  # but nixpkgs' default nodejs is 26 since 2026-12: EBADENGINE. The frontend is a vite
  # build that only needs a working node. Drop once nixpkgs' romm builds.
  romm = prev.romm.overrideAttrs (old: {
    passthru =
      old.passthru
      // {
        frontend = old.passthru.frontend.overrideAttrs (f: {
          npmFlags = (f.npmFlags or []) ++ ["--engine-strict=false"];
        });
      };
  });
}
