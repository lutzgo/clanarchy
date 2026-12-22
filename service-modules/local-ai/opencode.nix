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
              Loopback port of this endpoint's OpenAI-compatible surface: `tunnel.localPort` for the
              remote one, the backend's own port for a local one.
            '';
          };
          models = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            description = ''
              Models this endpoint serves, by the names it serves them under. Required: the driver has
              no catalogue, so an undeclared name is unselectable.
              Check: curl -s localhost:<port>/v1/models | jq -r '.data[].id'
            '';
          };
        };
      });
      default = [];
      description = ''
        Endpoints OpenCode can reach, in preference order. There is no automatic failover: a
        second entry is picked by hand with `/models`; `ai-status` shows which answer.
      '';
    };

    defaultModel = lib.mkOption {
      type = lib.types.str;
      example = "ernst/qwen3.6-35b-a3b";
      description = ''
        Model OpenCode starts on, as `<provider id>/<model>`. Asserted against `providers`.
      '';
    };

    contextBudgetTokens = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1000;
      description = ''
        Token ceiling on the context govim's opencode.nvim integration injects; over budget it
        refuses to send. One value per machine: size it for the endpoint you work on, and note
        that an Ollama fallback with a smaller window truncates silently.
      '';
    };

    tunnel = {
      enable = lib.mkEnableOption ''
        reaching a remote inference server over an ssh port-forward (machines without a usable
        GPU). The far end stays bound to loopback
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
          User on the far end. root: that is whose authorized_keys the inference role writes the
          forward-only key into.
        '';
      };

      localPort = lib.mkOption {
        type = lib.types.port;
        default = 11435;
        description = ''
          Local loopback port of the forward. 11435, because miralda's own Ollama holds 11434.
          Check what you reached: curl -s localhost:11435/v1/models | jq -r '.data[].id'
        '';
      };

      remotePort = lib.mkOption {
        type = lib.types.port;
        default = 11434;
        description = ''
          Loopback port of the inference server at the far end; must match the inference role's
          `port`, which its `permitopen` names.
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
          The far end's ssh host key, pinned. Mirrors
          vars/per-machine/ernst/openssh/ssh.id_ed25519.pub/value and remoteBuilder.hostPublicKey.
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
              # opencode.json, not config.json: OpenCode 2.x ignores config.json without a word (only
              # its auto-detected ollama provider and the paid `opencode/*` defaults showed up).
              # Schema: `provider.<id>` with `npm` and `options.baseURL`; anything else is ignored silently.
              xdg.configFile."opencode/opencode.json".text = builtins.toJSON {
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
