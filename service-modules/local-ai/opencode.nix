# roles.opencode: the CLI coding agent, pointed at llama-swap (local or tunnelled).
{lib, ...}: {
  description = "OpenCode CLI coding agent, pointed at one or more OpenAI-compatible endpoints (local, tunnelled, or both).";

  interface.options = {
    user = lib.mkOption {
      type = lib.types.str;
      default = "lgo";
      description = "Home Manager user to install OpenCode for.";
    };
    providers = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          id = lib.mkOption {
            type = lib.types.str;
            description = "Provider id, as written into OpenCode's `provider` attrset.";
          };
          label = lib.mkOption {
            type = lib.types.str;
            description = "Name OpenCode shows for this endpoint in its model picker.";
          };
          port = lib.mkOption {
            type = lib.types.port;
            description = ''
              Loopback port this endpoint's OpenAI-compatible surface answers
              on — `tunnel.localPort` for the remote one, the backend's own
              port for a local one.

              Per provider rather than derived: the local branch used to
              hardcode 11434 and so could not follow `roles.inference.port`.
            '';
          };
          models = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            description = ''
              Models this endpoint serves, under the names it serves them by.

              Not optional: the OpenAI-compatible driver has no catalogue for
              OpenCode to discover, so an undeclared name is unselectable even
              when the server has it.  A name here must be a key in the
              endpoint's `roles.models` (or an ollama tag, for an ollama
              backend) — it is no longer required to be an ollama registry
              TAG, which is the class of mistake that put `qwen3-coder:8b` —
              a tag that has never existed — into a restart loop for months.

                curl -s localhost:<port>/v1/models | jq -r '.data[].id'
            '';
          };
        };
      });
      default = [];
      description = ''
        Endpoints OpenCode can reach, in preference order.

        A SECOND ENTRY IS THE FALLBACK, AND IT IS A MANUAL ONE.  OpenCode
        reads one `model` at startup and has no automatic failover, so what a
        second provider buys is that `/models` in the TUI is a recovery step
        rather than a dead end.  `ai-status` says which endpoints answer.
      '';
    };

    defaultModel = lib.mkOption {
      type = lib.types.str;
      example = "ernst/qwen3.6-35b-a3b";
      description = ''
        Model OpenCode starts on, as `<provider id>/<model>`.  Must name a
        `providers` entry and one of its `models`; asserted, because the
        symptom otherwise is a 404 from a server three layers away.
      '';
    };

    contextBudgetTokens = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1000;
      description = ''
        Ceiling, in tokens, on the context govim's opencode.nvim integration
        will inject into a prompt (`vim.g.opencode_context_budget_tokens`).
        Over budget it REFUSES to send, which is the point: this is SN1's
        fail-closed guard.

        IT IS PER MACHINE, NOT PER PROVIDER, and there is only one of it.  So
        on a machine with both a 32768 endpoint and a 4096 fallback, a budget
        sized for the former will be silently truncated by the latter —
        ollama answers an over-long prompt HTTP 200 with the HEAD discarded
        (system prompt and tool definitions first) and then fabricates
        plausibly.  llama.cpp answers 400 instead, so the hazard is the
        fallback's alone.

        Set it against the endpoint you actually work on, and re-check it
        when `contextLength` or `roles.models` moves.  Reference points:
        govim's default is 1000, sized for a 4096 window; its own working
        diff measures ~2521 estimated tokens.
      '';
    };

    tunnel = {
      enable = lib.mkEnableOption ''
        reaching a REMOTE inference server over an SSH port-forward instead of
        a local one. For machines with no GPU worth the name, or none ROCm can
        use

        The far end is not, and should not be, exposed on the network:
        llama-swap binds 127.0.0.1 and machines/ernst/networking.nix records
        that deliberately. A forward keeps that true — the listener stays
        loopback-only on both ends
      '';

      remoteHost = lib.mkOption {
        type = lib.types.str;
        default = "ernst.skynet.lan";
        description = "Host running the inference server this machine should talk to.";
      };

      remoteUser = lib.mkOption {
        type = lib.types.str;
        default = "root";
        description = ''
          User to authenticate as on the far end. root, because that is whose
          `authorized_keys` the inference role writes the tunnel key into —
          and the key is restricted to one forward, so it grants no shell.
        '';
      };

      localPort = lib.mkOption {
        type = lib.types.port;
        default = 11435;
        description = ''
          Local port the forward listens on, loopback only.

          11435 rather than the obvious 11434 because miralda runs its OWN
          ollama on 11434 — machines/ernst/networking.nix records that as a
          fleet fact precisely so nobody copies `ssh -L 11434:...` and either
          gets a bind failure or, worse, silently talks to a local 7B at 4096
          context and believes the answer.

          Sanity check what you reached:
            curl -s localhost:11435/v1/models | jq -r '.data[].id'
        '';
      };

      remotePort = lib.mkOption {
        type = lib.types.port;
        default = 11434;
        description = ''
          Port the inference server listens on (loopback) at the far end.
          Must match the inference role's `port`, which is also what its
          `permitopen` restriction names.
        '';
      };

      hostNames = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = ["ernst" "ernst.skynet.lan" "10.0.50.10"];
        description = "Names/addresses the pinned host key below is valid for.";
      };

      hostPublicKey = lib.mkOption {
        type = lib.types.str;
        default = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILd954KHVjUAOX06pHP/+ou78tpo6OYKMQL2ew3eUqEt";
        description = ''
          The far end's SSH host public key, pinned so the tunnel never has to
          TOFU. Mirrors `vars/per-machine/ernst/openssh/ssh.id_ed25519.pub/value`
          — the same value `clanarchy.remoteBuilder.hostPublicKey` pins, and it
          has to be updated in both places if ernst's host key is regenerated.
        '';
      };
    };
  };

  perInstance = {settings, ...}: {
    nixosModule = {
      config,
      pkgs,
      lib,
      ...
    }: let
      gen = config.clan.core.vars.generators.ollama-tunnel-ssh;

      # Checked on the NixOS config: using `options` inside the HM module is infinite recursion.
      govimActive =
        settings.user == "lgo" && (config.clanarchy.users.lgo.enable or false);

      providerAttrs = lib.listToAttrs (map (p:
        lib.nameValuePair p.id {
          npm = "@ai-sdk/openai-compatible";
          name = p.label;
          options.baseURL = "http://127.0.0.1:${toString p.port}/v1";
          models = lib.genAttrs p.models (_: {});
        })
      settings.providers);

      declaredModels =
        lib.concatMap (p: map (m: "${p.id}/${m}") p.models) settings.providers;

      # Which endpoints answer. Falling back is `/models` in the TUI.
      aiStatus = pkgs.writeShellApplication {
        name = "ai-status";
        runtimeInputs = [pkgs.curl pkgs.jq];
        text =
          lib.concatMapStrings (p: ''
            printf '%-8s 127.0.0.1:%-6s ' ${lib.escapeShellArg p.id} ${toString p.port}
            if out=$(curl -fs --max-time 3 "http://127.0.0.1:${toString p.port}/v1/models" 2>/dev/null); then
              printf 'up    %s\n' "$(printf '%s' "$out" | jq -r '[.data[].id] | join(", ")')"
            else
              printf 'DOWN\n'
            fi
          '')
          settings.providers;
      };

      # Without this rule the model drops the opening <tool_call> tag: 13% valid calls instead of 100%.
      toolCallRule = pkgs.writeText "opencode-tool-call-rule.md" ''
        CRITICAL OUTPUT RULE: every function call MUST begin with a literal
        <tool_call> line and end with a literal </tool_call> line. The opening
        <tool_call> tag is mandatory and is the most commonly omitted part. Never
        emit <function=...> unless the immediately preceding line is <tool_call>.
      '';
    in
      lib.mkMerge [
        {
          assertions = [
            {
              assertion = settings.providers != [];
              message = ''
                roles.opencode on this machine declares no providers, so
                OpenCode would be installed pointing at nothing.
              '';
            }
            {
              assertion = lib.elem settings.defaultModel declaredModels;
              message =
                "roles.opencode: defaultModel \"${settings.defaultModel}\" names no"
                + " declared provider/model. Declared: "
                + lib.concatStringsSep ", " declaredModels;
            }
          ];

          # System-wide on purpose: nvf appends to PATH, so this copy shadows the one govim bundles.
          environment.systemPackages = [pkgs.opencode aiStatus];

          home-manager.users.${settings.user} = {lib, ...}:
            {
              # Schema: `provider.<id>` with `npm` and `options.baseURL`; anything else is ignored silently.
              xdg.configFile."opencode/config.json".text = builtins.toJSON {
                "$schema" = "https://opencode.ai/config.json";
                model = settings.defaultModel;
                provider = providerAttrs;
                instructions = ["${toolCallRule}"];
              };
            }
            // lib.optionalAttrs govimActive {
              # mkForce: govim sets a bare 1000, so any other value is a merge conflict.
              programs.nvf.settings.vim.globals.opencode_context_budget_tokens =
                lib.mkForce settings.contextBudgetTokens;
            };
        }

        (lib.mkIf settings.tunnel.enable {
          # Shared var declared by the client only: diverging definitions block every deploy.
          # Do not rename: that rotates the key on every machine.
          clan.core.vars.generators.ollama-tunnel-ssh = {
            share = true;

            files."tunnel_ed25519" = {
              secret = true;
              owner = "root";
              group = "root";
              mode = "0400";
            };
            files."tunnel_ed25519.pub".secret = false;

            runtimeInputs = [pkgs.openssh];
            script = ''
              ssh-keygen -t ed25519 -N "" -C "clanarchy-ollama-tunnel" \
                -f "$out/tunnel_ed25519"
            '';
          };

          programs.ssh.knownHosts."clanarchy-ollama-tunnel" = {
            inherit (settings.tunnel) hostNames;
            publicKey = settings.tunnel.hostPublicKey;
          };

          # System unit: the key is root-owned, and lgo's own ssh needs the YubiKey.
          systemd.services.ollama-tunnel = {
            description = "SSH port-forward to ${settings.tunnel.remoteHost}'s inference server";
            after = ["network-online.target"];
            wants = ["network-online.target"];
            wantedBy = ["multi-user.target"];

            serviceConfig = {
              ExecStart = lib.concatStringsSep " " [
                "${pkgs.openssh}/bin/ssh"
                "-NT"
                # Otherwise the unit looks healthy while forwarding nothing.
                "-o ExitOnForwardFailure=yes"
                "-o ServerAliveInterval=30"
                "-o ServerAliveCountMax=3"
                "-o StrictHostKeyChecking=yes"
                "-o IdentitiesOnly=yes"
                "-i ${gen.files."tunnel_ed25519".path}"
                "-L 127.0.0.1:${toString settings.tunnel.localPort}:127.0.0.1:${toString settings.tunnel.remotePort}"
                "${settings.tunnel.remoteUser}@${settings.tunnel.remoteHost}"
              ];
              # Laptops lose the link on every sleep.
              Restart = "always";
              RestartSec = "10s";
              DynamicUser = false;
              User = "root";
            };
            # Never give up while off the home LAN.
            startLimitIntervalSec = 0;
          };
        })
      ];
  };
}
