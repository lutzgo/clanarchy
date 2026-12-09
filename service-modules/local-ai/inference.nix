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
        Loopback port llama-swap listens on — the OpenAI-compatible surface
        every client talks to.

        11434 DELIBERATELY: it is the port ollama had, so existing clients
        and, more importantly, the jens tunnel's
        `permitopen="127.0.0.1:11434"` restriction keep working with no
        change at all.  Moving it means editing the opencode role's
        `remotePort` AND re-deploying jens, in that order.
      '';
    };

    swapPortRange = lib.mkOption {
      type = lib.types.port;
      default = 11500;
      description = ''
        First port llama-swap hands to the backends it spawns (its
        `startPort`).  They are loopback, ephemeral, and never contacted
        directly.
      '';
    };

    idleTtl = lib.mkOption {
      type = lib.types.ints.positive;
      default = 900;
      example = 300;
      description = ''
        Seconds a backend may sit idle before llama-swap unloads it, freeing
        VRAM for another member of the exclusive group.

        THIS IS THE SETTING THAT MAKES THE WHOLE ARRANGEMENT WORK, because
        llama-server's own router has no idle unload at all — it evicts only
        when `--models-max` is reached, and a non-LLM consumer like ComfyUI
        is not a router model, so it can never trigger that.  Without a ttl
        here the coder model holds 21.8 GiB indefinitely and image generation
        simply fails to find memory.

        900 s is a coding-session number: long enough that a pause to read a
        diff does not cost a 15-second reload, short enough that walking away
        returns the card. Measured reload cost from cold: ~4 s to evict and
        bring the other member up, ~15 s for the 18.5 GiB coder model.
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
          Total VRAM on the inference card, in MiB, as the driver reports
          it — `cat /sys/class/drm/cardN/device/mem_info_vram_total`, which
          is smaller than the marketing figure (a 24 GB card reports 24560
          MiB, not 24576).

          `null` disables the budget check entirely.  Set it on any machine
          whose inference card also drives a display.
        '';
      };

      reserveMiB = lib.mkOption {
        type = lib.types.ints.unsigned;
        default = 0;
        example = 1600;
        description = ''
          VRAM that must stay free for claimants OUTSIDE llama-swap's
          exclusive group — in practice the compositor holding the screen.

          This is not a safety margin, it is a measured floor: sum
          `amdgpu_gem_info` per process with the session idle and nothing
          else on the card.  A model is only allowed to exist if it fits in
          `totalMiB - reserveMiB`.
        '';
      };
    };

    stateDir = lib.mkOption {
      type = lib.types.path;
      default = "/srv/state/local-ai";
      description = ''
        Where models and runtime state live.  On zdata, per architecture
        invariant #7 — and this one is not a formality: the model set is tens
        of GiB and the old ollama store sat on `zroot/persist`, which is the
        pool that is not supposed to carry service data.  18.5 GiB of weights
        were on the root pool for a year because nothing said otherwise.
      '';
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "llama";
      description = ''
        Static system user everything in this role runs as.

        STATIC, NOT DynamicUser, and the reason is written in blood in the
        ollama era of this file: DynamicUser + impermanence means the persist
        entry is created root:root 0700 and the per-boot dynamic uid cannot
        write to it, so the daemon fails to create its model directory and
        every fetch dies with a permission error that names the wrong thing.
      '';
    };

    exposeOn = lib.mkOption {
      default = [];
      description = ''
        Point-to-point ULA addresses to expose llama-swap on, one per
        container that needs it.  Each entry gets a systemd socket, a
        socket-activated proxy to llama-swap's loopback port, and ONE
        firewall accept for its declared peer.

        WHY THIS EXISTS AT ALL.  llama-swap binds 127.0.0.1 and stays there;
        a container cannot reach the host's loopback.  M6 solved the same
        problem for Prometheus with a point-to-point veth (mon0), and every
        consumer here needs the same shape: its own /128 pair, its own accept
        rule, and no VLAN exposure whatsoever.

        WHY A LIST RATHER THAN TWO OPTIONS.  There were two consumers by the
        end of the first deploy — the monitoring container scraping /metrics
        and the Open WebUI container doing chat and STT — and the second was
        MISSED because the first had its own bespoke option and the second
        quietly had nothing listening on its address.  Open WebUI's voice
        input span forever and chat had no path either.  One mechanism, one
        list, so adding a consumer cannot half-happen.

        Each entry needs THREE things and all three are load-bearing:
          * a socket on `address` — binding is not enough on its own;
          * a firewall accept for `allowedSource` — ernst's host firewall
            drops anything unmatched, silently, and the proxy never sees the
            packet so it logs nothing;
          * the consumer pointed at `address`, not at localhost.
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
              HOST end of the veth to listen on — a literal address, never a
              wildcard. This is the whole containment: the only peer of that
              /128 is the container named below.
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
      accepting SSH port-forwards from clan machines that have no usable local
      inference (see the opencode role's `tunnel` option)

      This does NOT put the inference server on the network.  llama-swap stays
      bound to loopback; what this authorises is one dedicated key, restricted
      to forwarding a single loopback port and nothing else — no shell, no
      pty, no agent or X11 forwarding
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

      # One llama-server per model; ${PORT} is llama-swap's macro.
      # --jinja uses the GGUF's chat template (needed for tools); -fa on saves ~1.7 GiB at 32K.
      llamaCmd = name: let
        m = declared.${name};
      in
        lib.concatStringsSep " " ([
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
