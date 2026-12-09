# roles.models: the declared model set, fetched to zdata and hash-verified.
{lib, ...}: {
  description = "Models to fetch and declare. Fetched to zdata, hash-verified.";

  interface.options.models = lib.mkOption {
    default = {};
    description = ''
      Models this machine serves, keyed by the name clients request. Each is a URL, a hash
      and a context window; the same set feeds the fetcher and llama-swap.
      Verify before committing: nix store prefetch-file --hash-type sha256 --json <url> | jq -r .hash
    '';
    type = lib.types.attrsOf (lib.types.submodule ({name, ...}: {
      options = {
        url = lib.mkOption {
          type = lib.types.str;
          description = "Direct download URL for the GGUF. Must be verified before it is committed.";
        };
        hash = lib.mkOption {
          type = lib.types.str;
          example = "sha256-…";
          description = "SRI hash of the file at `url`, from `nix store prefetch-file`.";
        };
        filename = lib.mkOption {
          type = lib.types.str;
          default = baseNameOf name;
          description = "Name the file is stored under in the model directory.";
        };

        subdir = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "checkpoints";
          description = ''
            Directory below the model directory, "" for the top level. ComfyUI finds models by
            category directory (checkpoints, loras, vae). extraFiles inherit it.
          '';
        };
        description = lib.mkOption {
          type = lib.types.str;
          default = name;
          description = "Human-readable label, shown in client model pickers.";
        };

        contextLength = lib.mkOption {
          type = lib.types.ints.positive;
          example = 32768;
          description = ''
            `-c` for this model. Required, no default: the window moves only when this line is
            edited. Overflow is an HTTP 400 naming both token counts. Size it against VRAM.
          '';
        };

        residentVramMiB = lib.mkOption {
          type = lib.types.nullOr lib.types.ints.positive;
          default = null;
          example = 22800;
          description = ''
            Measured resident VRAM in MiB, never estimated. Measure with display-manager stopped
            and under load: cat /sys/class/drm/card1/device/mem_info_vram_used
            With inference.vram.totalMiB set, a model that does not fit under the reserve fails
            evaluation; null warns.
          '';
        };

        kvCacheType = lib.mkOption {
          type = lib.types.enum ["f16" "q8_0" "q4_0"];
          default = "f16";
          description = ''
            `--cache-type-k` and `--cache-type-v`, always both: quantising only K costs ~45% of
            decode. q8_0 halves the KV cache for roughly 12-15% of decode; take it for a 64K window.
          '';
        };

        servedByLlama = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Whether llama-server loads this entry. False for weights other backends load (whisper,
            diffusion checkpoints); they are still fetched and hash-verified.
          '';
        };

        mmproj = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = ''
            Filename of the multimodal projector; declare the file itself in extraFiles.
          '';
        };

        extraFiles = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule {
            options = {
              url = lib.mkOption {
                type = lib.types.str;
                description = "Verified URL.";
              };
              hash = lib.mkOption {
                type = lib.types.str;
                description = "SRI hash.";
              };
            };
          });
          default = {};
          description = ''
            Additional files fetched beside the model, keyed by filename (projectors).
          '';
        };

        extraArgs = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          example = ["--n-cpu-moe 4"];
          description = ''
            Extra llama-server arguments, appended verbatim. On an MoE, `--n-cpu-moe N` keeps the
            expert tensors of the first N layers in system RAM; prefer it over overriding -ngl.
          '';
        };
      };
    }));
  };

  perInstance = {
    settings,
    roles,
    machine,
    ...
  }: {
    nixosModule = {
      config,
      pkgs,
      lib,
      ...
    }: let
      inf = roles.inference.machines.${machine.name}.settings or null;
      stateDir =
        if inf != null
        then inf.stateDir
        else "/srv/state/local-ai";
      user =
        if inf != null
        then inf.user
        else "llama";
      modelsDir = "${stateDir}/models";

      # Path relative to the model directory; extraFiles sit beside their model.
      relOf = m: file:
        if m.subdir == ""
        then file
        else "${m.subdir}/${file}";

      jobs = lib.flatten (lib.mapAttrsToList (
          name: m:
            [
              {
                file = relOf m m.filename;
                inherit (m) url hash;
              }
            ]
            ++ lib.mapAttrsToList (fn: f: {
              file = relOf m fn;
              inherit (f) url hash;
            })
            m.extraFiles
        )
        settings.models);
    in {
      assertions = [
        {
          assertion = inf != null;
          message = ''
            @clanarchy/local-ai: ${machine.name} holds roles.models but not
            roles.inference.  Fetching models onto a machine that serves none
            is almost certainly a mistake in clan.nix; if it is deliberate,
            say so here rather than removing this assertion.
          '';
        }
      ];

      # A oneshot on a timer, not a store path (models live on zdata) and not on the
      # deploy path: a new model is fetched by `systemctl start llama-models-fetch`.
      # A hash mismatch fails hard and leaves the file alone.
      systemd.timers.llama-models-fetch = {
        description = "Fetch declared local-ai models shortly after boot";
        wantedBy = ["timers.target"];
        timerConfig = {
          OnBootSec = "30s";
          AccuracySec = "5s";
          Unit = "llama-models-fetch.service";
        };
      };

      systemd.services.llama-models-fetch = {
        description = "Fetch and verify declared local-ai models";
        after = ["network-online.target"];
        wants = ["network-online.target"];

        # restartIfChanged = false: otherwise adding a model puts the download on the deploy path.
        restartIfChanged = false;
        stopIfChanged = false;

        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = user;
          Group = user;
          TimeoutStartSec = "6h";
          StateDirectory = "local-ai-fetch";
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ReadWritePaths = [stateDir];
          MemoryDenyWriteExecute = true;
          RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];

          CapabilityBoundingSet = [""];
          AmbientCapabilities = [""];
          SystemCallFilter = ["@system-service" "~@resources" "~@privileged"];
          SystemCallErrorNumber = "EPERM";
          SystemCallArchitectures = "native";
          ProtectProc = "invisible";
          ProcSubset = "pid";
          ProtectClock = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
          RemoveIPC = true;
          UMask = "0077";
          # No IPAddressDeny: model hosts are a CDN. The hash is the control.

          # No restart of llama-swap needed: it opens the file only when a request spawns the model.
        };

        script = ''
          set -euo pipefail
          mkdir -p ${modelsDir}

          fetch() {
            local file="$1" url="$2" want="$3"
            local dest="${modelsDir}/$file"

            # `file` may carry a subdirectory (roles.models' `subdir`), so
            # the parent is created per-file rather than once above.
            mkdir -p "$(${pkgs.coreutils}/bin/dirname "$dest")"

            if [ -f "$dest" ]; then
              local have
              have=$(${pkgs.nix}/bin/nix hash file --type sha256 --sri "$dest")
              if [ "$have" = "$want" ]; then
                echo "ok      $file"
                return 0
              fi
              echo "MISMATCH $file: have $have, want $want" >&2
              echo "         refusing to overwrite; move it aside by hand" >&2
              return 1
            fi

            # RESUMABLE, and it has to be.  Measured on the first deploy:
            # HuggingFace served the first three files at ~29 MB/s and then
            # throttled the 18 GiB one to 2 MB/s — a 77-minute tail.  A
            # download that long WILL be interrupted, by a deploy, a reboot
            # or an operator, and without --continue-at every interruption
            # discarded everything: `fetch` tests for the FINAL name, so a
            # rerun re-opened "$dest.part" and started from zero.  8.8 GiB
            # was nearly thrown away exactly that way.
            #
            # `--continue-at -` resumes from the current .part length. If
            # the server ignores Range, curl fails loudly rather than
            # silently appending to a truncated file — and the hash check
            # below is the backstop for anything subtler.
            if [ -f "$dest.part" ]; then
              echo "resume  $file (from $(${pkgs.coreutils}/bin/stat -c %s "$dest.part") bytes)"
            else
              echo "fetch   $file"
            fi
            ${pkgs.curl}/bin/curl -fSL --retry 5 --retry-delay 10 \
              --continue-at - -o "$dest.part" "$url"
            local got
            got=$(${pkgs.nix}/bin/nix hash file --type sha256 --sri "$dest.part")
            if [ "$got" != "$want" ]; then
              rm -f "$dest.part"
              echo "HASH MISMATCH after download of $file" >&2
              echo "  want $want" >&2
              echo "  got  $got" >&2
              return 1
            fi
            mv -f "$dest.part" "$dest"
            echo "done    $file"
          }

          ${lib.concatMapStringsSep "\n" (
              j: ''fetch ${lib.escapeShellArg j.file} ${lib.escapeShellArg j.url} ${lib.escapeShellArg j.hash}''
            )
            jobs}
        '';
      };
    };
  };
}
