# roles.inference: llama-swap on loopback, spawning one llama-server per model.
{
  lib,
  mkBridges,
}: {
  description = "llama-swap in front of llama-server in router mode. Loopback only.";

  interface.options = {
    port = lib.mkOption {
      type = lib.types.port;
      default = 11434;
      description = ''
        Loopback port llama-swap listens on. 11434 so the laptops' tunnel restriction
        (`permitopen="127.0.0.1:11434"`) keeps working; moving it means changing the opencode
        role's `remotePort` and redeploying the laptops.
      '';
    };

    swapPortRange = lib.mkOption {
      type = lib.types.port;
      default = 11500;
      description = ''
        First loopback port llama-swap hands to the backends it spawns.
      '';
    };

    idleTtl = lib.mkOption {
      type = lib.types.ints.positive;
      default = 900;
      example = 300;
      description = ''
        Seconds a backend may sit idle before llama-swap unloads it and frees the VRAM for
        another member of the exclusive group. 900 s spans a pause in a coding session; a
        cold reload costs about 15 s.
      '';
    };

    # The card is shared with the TV session, which llama-swap cannot evict.
    # The reserve is declared and an assertion keeps every model under it.
    vram = {
      totalMiB = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        example = 24560;
        description = ''
          Total VRAM of the inference card in MiB, from
          /sys/class/drm/cardN/device/mem_info_vram_total (a 24 GB card reports 24560).
          null disables the budget check; set it when the card also drives a display.
        '';
      };

      reserveMiB = lib.mkOption {
        type = lib.types.ints.unsigned;
        default = 0;
        example = 1600;
        description = ''
          VRAM that must stay free for claimants outside llama-swap (the compositor). A measured
          floor, not a margin: a model must fit in totalMiB - reserveMiB.
        '';
      };
    };

    stateDir = lib.mkOption {
      type = lib.types.path;
      default = "/srv/state/local-ai";
      description = ''
        Where models and runtime state live. On zdata, not the root pool.
      '';
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "llama";
      description = ''
        Static system user for everything in this role. Not DynamicUser: with impermanence the
        per-boot uid cannot write its state directory.
      '';
    };

    exposeOn = lib.mkOption {
      default = [];
      description = ''
        Point-to-point ULA addresses to expose llama-swap on, one per container. Each entry gets
        a socket, a socket-activated proxy to the loopback port and one firewall accept for its
        peer. The consumer must be pointed at `address` and declare the veth itself.
      '';
      type = lib.types.listOf (lib.types.submodule {
        options = {
          name = lib.mkOption {
            type = lib.types.str;
            example = "monitoring";
            description = "Unit-name suffix. Must be unique and systemd-safe.";
          };
          address = lib.mkOption {
            type = lib.types.str;
            example = "fdca:fe90::1";
            description = ''
              Host end of the veth: a literal address whose only peer is the container below.
            '';
          };
          allowedSource = lib.mkOption {
            type = lib.types.str;
            example = "fdca:fe90::2";
            description = ''
              CONTAINER end, and the one address permitted to connect.
              Its absence is silent — the scrape or request simply times out.
            '';
          };
        };
      });
    };

    remoteClients.enable = lib.mkEnableOption ''
      accepting ssh port-forwards from clan machines without local inference. llama-swap stays
      on loopback; one dedicated key may forward that one port and nothing else
    '';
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
      inherit (settings) stateDir user port;
      modelsDir = "${stateDir}/models";

      # ROCm llama.cpp from the flake's nixpkgs. rocmGpuTargets is a list.
      llamaCpp = pkgs.llama-cpp.override {
        rocmSupport = true;
        rocmGpuTargets = ["gfx1100"];
      };

      # The model set comes from roles.models on the same machine: one source for fetcher and server.
      declared =
        roles.models.machines.${machine.name}.settings.models or {};

      # Only entries llama-server can load.
      modelNames =
        lib.filter (n: declared.${n}.servedByLlama)
        (lib.attrNames declared);

      # Must match relOf in models.nix, or a model downloads and then fails to load.
      relOf = m: file:
        if m.subdir == ""
        then file
        else "${m.subdir}/${file}";
      fileOf = name: let m = declared.${name}; in "${modelsDir}/${relOf m m.filename}";

      # Refuses a load the card cannot hold right now (the TV session playing a film takes more than its
      # reserve). Without it llama-server sat 5 min in the health check per request, thrashing the GPU
      # under Kodi, and every client retry started another one (2026-12-10: 53 times in one evening).
      vramGuard = pkgs.writeShellScript "llama-vram-guard" ''
        # Waits up to 30 s: on a swap the previous model's memory is released a moment after its
        # process is stopped, and refusing in that gap failed a voice request (2026-12-11).
        need=$1; shift
        for d in /sys/class/drm/card*/device; do
          [ -r "$d/mem_info_vram_total" ] || continue
          total=$(( $(cat "$d/mem_info_vram_total") / 1048576 ))
          [ "$total" -eq ${toString (settings.vram.totalMiB or 0)} ] || continue
          for _ in $(seq 60); do
            free=$(( total - $(cat "$d/mem_info_vram_used") / 1048576 ))
            [ "$free" -ge "$need" ] && break
            sleep 0.5
          done
          if [ "$free" -lt "$need" ]; then
            echo "llama-vram-guard: $free MiB VRAM free, $need needed; not loading" >&2
            exit 1
          fi
        done
        exec "$@"
      '';

      # One llama-server per model; ${PORT} is llama-swap's macro.
      # --jinja uses the GGUF's chat template (needed for tools); -fa on saves ~1.7 GiB at 32K.
      llamaCmd = name: let
        m = declared.${name};
      in
        lib.concatStringsSep " " (lib.optional (settings.vram.totalMiB != null && m.residentVramMiB != null)
          "${vramGuard} ${toString m.residentVramMiB}"
          ++ [
            "${llamaCpp}/bin/llama-server"
            "--host 127.0.0.1 --port \${PORT}"
            "-m ${fileOf name}"
            "-c ${toString m.contextLength}"
            "--cache-type-k ${m.kvCacheType}"
            "--cache-type-v ${m.kvCacheType}"
            "-ngl 999 -fa on --jinja"
            "--alias ${name}"
            "--metrics"

            # Thinking is off by default: plain OpenAI clients (karakeep) otherwise get empty content
            # and retry forever. A request's chat_template_kwargs overrides this.
            "--chat-template-kwargs '{\"enable_thinking\":false}'"
          ]
          ++ lib.optional (m.mmproj != null) "--mmproj ${modelsDir}/${relOf m m.mmproj}"
          ++ m.extraArgs);

      # One exclusive GPU group; every llama-served model joins it automatically.
      # Whisper is not a member: it runs on CPU and would only evict the LLM.
      swapMembers =
        modelNames
        ++ lib.optional imagegenEnabled "comfyui";

      speechRole = roles.speech.machines.${machine.name}.settings or null;
      imagegenRole = roles.imagegen.machines.${machine.name}.settings or null;
      speechEnabled = speechRole != null;
      imagegenEnabled = imagegenRole != null;

      # ComfyUI is pinned to the pre-2026-11-30 nixpkgs: aotriton is not in cache.nixos.org and
      # would compile for hours. Remove the pin once `nix path-info --store https://cache.nixos.org`
      # finds the current aotriton.
      comfyuiNixpkgs =
        import (builtins.fetchTarball {
          url = "https://releases.nixos.org/nixos/unstable/nixos-26.11pre1125864.2786a2a72088/nixexprs.tar.xz";
          sha256 = "0m3pwjx19c3zq3cjk403aj43d1363lhp25wz9gs8ghis2x4000d4";
        }) {
          inherit (pkgs.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        };
      comfyuiPkg = comfyuiNixpkgs.callPackage ../pkgs/comfyui {};

      # A model's subdir is its ComfyUI category; the mapping is derived from the declarations.
      comfyModelCategories =
        lib.unique
        (lib.filter (s: s != "")
          (lib.mapAttrsToList (_: m: m.subdir) declared));

      comfyExtraModelPaths =
        pkgs.writeText "comfyui-extra-model-paths.yaml"
        (builtins.toJSON {
          clanarchy =
            {
              base_path = modelsDir;
              # False: nothing may write into the hash-verified store.
              is_default = false;
            }
            // lib.listToAttrs (map (c: {
                name = c;
                value = c;
              })
              comfyModelCategories);
        });

      comfyuiCmd = lib.concatStringsSep " " ([
          "${comfyuiPkg}/bin/comfyui"
          "--listen 127.0.0.1 --port \${PORT}"

          # The store copy is read-only; this relocates everything ComfyUI writes.
          "--base-directory ${imagegenRole.stateDir}"

          "--extra-model-paths-config ${comfyExtraModelPaths}"
        ]
        ++ imagegenRole.extraArgs);

      swapConfig = {
        healthCheckTimeout = 300;
        logLevel = "info";
        startPort = settings.swapPortRange;

        models =
          # llama-swap spawns each backend; `cmd` is mandatory (it has no externally-managed mode).
          lib.listToAttrs (map (name: {
              inherit name;
              value = {
                cmd = llamaCmd name;
                ttl = settings.idleTtl;
                checkEndpoint = "/health";
                name = declared.${name}.description;
              };
            })
            modelNames)
          // lib.optionalAttrs speechEnabled {
            whisper = {
              cmd = lib.concatStringsSep " " [
                "${speechPackage}/bin/whisper-server"
                "--host 127.0.0.1 --port \${PORT}"
                "-m ${modelsDir}/${speechRole.model}"
                # OpenAI-shaped; the default /inference is not what Open WebUI speaks.
                "--inference-path /v1/audio/transcriptions"
                "-t ${toString speechRole.threads}"
                "-l ${speechRole.language}"
              ];
              ttl = settings.idleTtl;
              checkEndpoint = "/health";
              name = "Whisper (speech to text)";

              # Hidden from /v1/models (not a chat model); routing by name still works.
              unlisted = true;
            };
          }
          // lib.optionalAttrs imagegenEnabled {
            comfyui = {
              # llama-swap must own the process: killing it on ttl is what frees the VRAM.
              cmd = comfyuiCmd;

              proxy = "http://127.0.0.1:\${PORT}";
              ttl = settings.idleTtl;
              checkEndpoint = "/system_stats";
              name = "ComfyUI (image generation)";

              # Hidden from /v1/models, like whisper.
              unlisted = true;
            };
          };

        groups =
          {
            # One member resident at a time.
            gpu = {
              swap = true;
              exclusive = true;
              members = swapMembers;
            };
          }
          # CPU backends need an explicit non-exclusive group: an ungrouped model lands in llama-swap's
          # implicit exclusive group and evicts the LLM.
          // lib.optionalAttrs speechEnabled {
            cpu = {
              swap = false;
              exclusive = false;
              members = ["whisper"];
            };
          };
      };

      swapConfigFile =
        pkgs.writeText "llama-swap.yaml"
        (builtins.toJSON swapConfig); # llama-swap parses YAML; JSON is valid YAML

      # The GPU target is set on the llama-cpp that whisper-cpp builds against (a list).
      speechPackage = pkgs.whisper-cpp.override {
        rocmSupport = true;
        llama-cpp = pkgs.llama-cpp.override {
          rocmSupport = true;
          rocmGpuTargets = [speechRole.gpuTarget];
        };
      };

      tunnelPubKeyPath =
        config.clan.core.settings.directory
        + "/vars/shared/ollama-tunnel-ssh/tunnel_ed25519.pub/value";
      tunnelPubKey =
        if builtins.pathExists tunnelPubKeyPath
        then lib.removeSuffix "\n" (builtins.readFile tunnelPubKeyPath)
        else null;
    in
      lib.mkMerge [
        {
          assertions =
            [
              {
                assertion = declared != {};
                message = ''
                  @clanarchy/local-ai: ${machine.name} holds roles.inference but
                  declares no models.  Add it to roles.models — the two are
                  deliberately separate roles reading ONE attrset, so that the
                  fetcher and llama-server's preset INI cannot disagree, and an
                  inference server with an empty model set is a configuration
                  mistake rather than a valid state.
                '';
              }
            ]
            # One assertion per model: the group is exclusive, so each must fit alone.
            ++ lib.optionals (settings.vram.totalMiB != null)
            (map (n: let
                m = declared.${n};
                ceiling = settings.vram.totalMiB - settings.vram.reserveMiB;
              in {
                assertion = m.residentVramMiB == null || m.residentVramMiB <= ceiling;
                message = ''
                  @clanarchy/local-ai: model "${n}" does not fit on
                  ${machine.name}'s inference card under the session reserve.

                    measured resident   ${toString m.residentVramMiB} MiB
                    card total          ${toString settings.vram.totalMiB} MiB
                    session reserve     ${toString settings.vram.reserveMiB} MiB
                    ceiling             ${toString ceiling} MiB
                    OVER BY             ${toString (m.residentVramMiB - ceiling)} MiB

                  The reserve is what the compositor holding the TV needs.
                  Taking it is not a slow degradation — gamescope answers a
                  framebuffer pin that returns ENOMEM by calling abort(), and
                  the display manager relogs it in, so the television
                  crash-loops until the model's idle ttl expires.

                  Three levers, cheapest first:

                    * lower `contextLength` — on this architecture only a
                      quarter of the layers hold KV, so halving the window
                      buys a few hundred MiB and costs little;
                    * `extraArgs = [ "--n-cpu-moe N" ]` — moves the expert
                      tensors of the first N layers to system RAM and leaves
                      attention and KV on the GPU;
                    * a smaller quantisation, which is a measurement and not
                      a swap: check tool-call fidelity before believing it.

                  Lowering `vram.reserveMiB` is the lever that LOOKS cheapest
                  and is not — it is a measured floor, not a safety margin.
                '';
              })
              modelNames);

          # A warning: an unmeasured model is allowed but must not be silent.
          warnings =
            lib.optionals (settings.vram.totalMiB != null)
            (map (n: ''
              @clanarchy/local-ai: model "${n}" has no `residentVramMiB`, so
              ${machine.name}'s VRAM budget cannot check it.  It is exempt
              from the reserve by omission rather than by measurement, which
              is the state the budget exists to make visible.  Measure it with
              the command in the option's description.
            '') (lib.filter (n: declared.${n}.residentVramMiB == null) modelNames));

          users.users.${user} = {
            isSystemUser = true;
            group = user;
            home = stateDir;
            createHome = false;
            description = "Local AI inference (llama.cpp)";
          };
          users.groups.${user} = {};

          systemd.tmpfiles.rules =
            [
              "d ${stateDir} 0750 ${user} ${user} -"
              "d ${modelsDir} 0750 ${user} ${user} -"
              # ROCm utilities hard-code /opt/rocm/hip.
              "L+ /opt/rocm/hip - - - - ${pkgs.rocmPackages.clr}"
            ]
            # ComfyUI's writable tree, owned by llama-swap's user.
            # custom_nodes must exist: ComfyUI lists it before creating anything and dies without it.
            ++ lib.optionals imagegenEnabled [
              "d ${imagegenRole.stateDir} 0750 ${user} ${user} -"
              "d ${imagegenRole.stateDir}/custom_nodes 0750 ${user} ${user} -"
            ];

          # No HSA_OVERRIDE_GFX_VERSION: gfx1100 is supported natively.
          services.llama-swap = {
            enable = true;
            # Host only; the port is a separate option (a host:port here fails with "too many colons").
            listenAddress = "127.0.0.1";
            port = port;
            openFirewall = false;
            settings = swapConfig;
          };

          systemd.services.llama-swap = {
            # No ordering on the fetch: After= would queue a deploy behind a download.

            # No 503 gate in front of consumers (tried, removed in #309). The card is arbitrated by the
            # VRAM reserve and the htpc role's gpu.preempt.units.

            environment = {
              ROCR_VISIBLE_DEVICES = "0";
              HOME = stateDir;
            };

            serviceConfig = {
              User = lib.mkForce user;
              Group = lib.mkForce user;

              # llama-swap forks the model processes, so its sandbox must carry every ROCm requirement.
              # A mistake here fails on the first GPU request, not at deploy.
              PrivateDevices = false;

              # `char-drm`, not /dev/dri: a directory in DeviceAllow denies every render node and
              # llama-server falls back to CPU silently (6.7 tok/s).
              DeviceAllow = ["/dev/kfd rw" "char-drm rw"];

              # ComfyUI's base directory must be writable.
              ReadWritePaths =
                [stateDir]
                ++ lib.optional imagegenEnabled imagegenRole.stateDir;
              NoNewPrivileges = true;
              ProtectHome = true;

              # ROCm JITs GPU kernels and needs W+X; the module default kills every model on first GPU use.
              MemoryDenyWriteExecute = lib.mkForce false;

              # The children need the ROCm ioctl surface.
              SystemCallFilter = lib.mkForce ["@system-service" "~@privileged"];
            };
          };
        }
        (mkBridges {
          inherit pkgs;
          unit = "llama-bridge";
          what = "llama-swap";
          targetPort = port;
          bridges = settings.exposeOn;
          extraAfter = ["llama-swap.service"];
        })
        {
          # The ssh forward for laptops: no shell, one destination (loopback:11434).
          # Do not rename the generator: it is shared, and a rename rotates the key everywhere.
          users.users.root.openssh.authorizedKeys.keys = lib.optionals (settings.remoteClients.enable && tunnelPubKey != null) [
            ''restrict,port-forwarding,permitopen="127.0.0.1:${toString port}" ${tunnelPubKey}''
          ];

          warnings = lib.optional (settings.remoteClients.enable && tunnelPubKey == null) ''
            local-ai: remoteClients is enabled on this machine but
            vars/shared/ollama-tunnel-ssh/tunnel_ed25519.pub does not exist yet,
            so no key has been authorised and the tunnel will be refused. Run
            `clan vars generate <the client machine>`, then redeploy this one.
          '';
        }
      ];
  };
}
