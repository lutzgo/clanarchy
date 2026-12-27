# roles.hermes: Hermes Agent (NousResearch) in an nspawn container. It talks to llama-swap
# and to mneme's tools over one point-to-point leg; both bridges are `exposeOn` entries of
# roles.inference and roles.agent in clan.nix.
{lib, ...}: {
  description = "Hermes Agent: the household's chat agent with memory, schedules and tools.";

  interface.options.agents = lib.mkOption {
    default = {};
    description = ''
      One Hermes per principal, each in its own container named after the attribute. Vars, secrets
      and units take that name as prefix, so the agent `hermes` keeps `hermes-api`, `hermes-hass`, ...
    '';
    type = lib.types.attrsOf (lib.types.submodule ({name, ...}: {
      options = {
        mac = lib.mkOption {
          type = lib.types.str;
          description = "Container eth0 MAC, from machines/ernst/allocations.nix. Needs a UDM DHCP reservation before deploy.";
        };
        uid = lib.mkOption {
          type = lib.types.int;
          description = "Static uid/gid, from machines/ernst/allocations.nix. Owns `stateDir` on zdata.";
        };
        stateDir = lib.mkOption {
          type = lib.types.str;
          default = "/srv/state/${name}";
          description = "Hermes's home on the host: config, memories, skills, sessions, workspace.";
        };
        model = lib.mkOption {
          type = lib.types.str;
          description = "llama-swap model name. Must be a `roles.models` entry with at least 64K context (asserted).";
        };
        leg = {
          veth = lib.mkOption {
            type = lib.types.str;
            description = "Host-global veth name of the point-to-point leg.";
          };
          hostAddress6 = lib.mkOption {
            type = lib.types.str;
            description = "Host end; llama-swap's and mneme's bridges listen here.";
          };
          localAddress6 = lib.mkOption {
            type = lib.types.str;
            description = "Container end; the bridges' `allowedSource`.";
          };
        };
        api = {
          port = lib.mkOption {
            type = lib.types.port;
            default = 8642;
            description = "Hermes's OpenAI-compatible API server inside the container.";
          };
          allowFrom = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "VLAN addresses that may reach the API server (Open WebUI). Empty: nobody.";
          };
          legPort = lib.mkOption {
            type = lib.types.port;
            default = 8643;
            description = "Port on the container end of the leg, proxied to the API server, for mneme's handoff.";
          };
        };
        media = {
          jellyfinUrl = lib.mkOption {
            type = lib.types.str;
            default = "";
            description = "Jellyfin base URL as the container reaches it. Empty: no media tools. Prompts for an API key.";
          };
          jellyfinKeyGenerator = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            example = "hermes-jellyfin";
            description = ''
              Reuse another agent's Jellyfin key generator instead of prompting for this agent's own
              (`<name>-jellyfin`). The key is server-wide and the tools are read-only, so one is enough.
            '';
          };
          immichUrl = lib.mkOption {
            type = lib.types.str;
            default = "";
            description = "Immich base URL (also the prefix of photo links). Empty: no photo tools. Prompts for an API key.";
          };
        };
        drawings.url = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "https://draw.goclan.org";
          description = ''
            Excaliself base URL. Empty: no drawing tools. Prompts for an access token of the person
            this agent works for (Excaliself -> Settings -> AI assistants -> New token), so it
            needs their first sign-in before the deploy that sets it.
          '';
        };
        matrix = {
          homeserver = lib.mkOption {
            type = lib.types.str;
            default = "";
            description = "Matrix homeserver URL. Empty: no Matrix channel.";
          };
          userId = lib.mkOption {
            type = lib.types.str;
            default = "";
            example = "@hermes:matrix.goclan.org";
            description = "The agent's Matrix account.";
          };
          passwordGenerator = lib.mkOption {
            type = lib.types.str;
            default = "matrix-accounts";
            description = "Clan vars generator holding that account's password.";
          };
          passwordFile = lib.mkOption {
            type = lib.types.str;
            default = "hermes-password";
            description = "File of `passwordGenerator` that holds the password.";
          };
          allowedUsers = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "Matrix accounts the agent answers. Everyone else is ignored.";
          };
          homeRoom = lib.mkOption {
            type = lib.types.str;
            default = "";
            example = "!abc:matrix.goclan.org";
            description = "Room scheduled jobs and voice handoffs deliver to. Element swallows /sethome, so it is set here.";
          };
          freeResponseRooms = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "Room ids where the agent answers every message from an allowed user. A room with more than two members is a group, where it otherwise answers only when mentioned.";
          };
          autoThread = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Answer group messages in a new thread (Hermes's default). False keeps replies in the room.";
          };
        };
        homeAssistant = {
          url = lib.mkOption {
            type = lib.types.str;
            default = "";
            description = "Home Assistant base URL as the container reaches it. Empty: no HA tools. Prompts for a long-lived access token.";
          };
          denyEntities = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = ["lock.*" "alarm_control_panel.*"];
            description = "Entity globs the HA tools never list, read or act on (`HASS_ENTITY_DENYLIST`).";
          };
        };
        denyCommands = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [
            "clan machines *"
            "clan vars *"
            "clan flash*"
            "nixos-rebuild*"
            "gh pr merge*"
            "git push*"
          ];
          description = "`approvals.deny` globs: commands the agent may never run, whatever it is told.";
        };
        disabledToolsets = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          example = ["terminal" "file" "code_execution"];
          description = ''
            Hermes toolsets this agent never gets (`agent.disabled_toolsets`), by the names in the
            pinned hermes-agent's tools/toolsets.py. An agent for someone who does not run a
            server needs no shell, file or code tools: its work goes through the house's MCP tools.
          '';
        };
        toolsPrompt = lib.mkOption {
          type = lib.types.str;
          description = "The SOUL.md paragraph that names this agent's tools and whose mailbox, calendars and files they reach.";
        };
        extraRules = lib.mkOption {
          type = lib.types.str;
          default = "";
          description = "SOUL.md line after the generic rules, for tools only this agent has (e.g. the ledger).";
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
      inputs,
      ...
    }: let
      inferencePort = roles.inference.machines.${machine.name}.settings.port or 11434;
      agentSettings = roles.agent.machines.${machine.name}.settings or null;
      declared = roles.models.machines.${machine.name}.settings.models or {};
      mneme = pkgs.callPackage ../pkgs/mneme {};
      # The official plugin, at the commit Hermes's own catalog names for this Hermes pin.
      hassPlugin =
        pkgs.runCommand "homeassistant" {
          src = pkgs.fetchFromGitHub {
            owner = "NousResearch";
            repo = "hermes-official-plugins";
            rev = "a2cd37a61a887b9f82125be046bb7e096e349610";
            hash = "sha256-qf8kYy+2cY9/fK4lZZkymNTcrUxJ9PZukwF5b2MdlOo=";
          };
        } ''
          cp -r $src/homeassistant $out
          chmod -R u+w $out
          # Hermes built from the flake reports version 0.0.0, so the plugin's minimum-version
          # check would skip it. The pin above is the version match.
          sed -i '/^requires_hermes:/d' $out/plugin.yaml
        '';

      # One container per agent; `name` prefixes its vars, secrets and units.
      agentModule = name: settings: let
        secretsDir = "${config.clanarchy.containerDefaults.secretsRoot}/${name}-secrets";
        restartUnits = ["${name}-secrets.service" "container@${name}.service"];
        keyGen = config.clan.core.vars.generators."${name}-api";
        host = "[${settings.leg.hostAddress6}]";
        # The mneme principal that serves this agent: the one exposed on its leg.
        house =
          if agentSettings == null
          then null
          else lib.findFirst (p: lib.any (b: b.address == settings.leg.hostAddress6) p.exposeOn) null (lib.attrValues agentSettings.principals);
        jellyfin = settings.media.jellyfinUrl != "";
        jellyfinGen =
          if settings.media.jellyfinKeyGenerator != null
          then settings.media.jellyfinKeyGenerator
          else "${name}-jellyfin";
        immich = settings.media.immichUrl != "";
        drawings = settings.drawings.url != "";
        matrix = settings.matrix.homeserver != "";
        hass = settings.homeAssistant.url != "";
        # A blank answer would stage an empty key and re-prompt on every deploy.
        keyPrompt = what: where: {
          files."key".secret = true;
          files."key".restartUnits = restartUnits;
          prompts."key" = {
            description = "${what} API key for the Hermes agent (${where})";
            type = "hidden";
          };
          runtimeInputs = [pkgs.coreutils];
          script = ''
            set -euo pipefail
            key=$(tr -d '\n' < "$prompts/key")
            [ -n "$key" ] || { echo "empty key" >&2; exit 1; }
            printf '%s' "$key" > "$out/key"
          '';
        };
        soul = pkgs.writeText "hermes-soul.md" ''
          # Who you are

          You are the assistant of one private household and run entirely on a server in that
          home. You answer in the language the person used; German and English are mixed here.
          Be brief and concrete. When you do not know, say so.

          ${settings.toolsPrompt}
          Reach for the memory first for anything about this house or its people.
          You may draft and prepare; sending, deleting, merging and deploying are the person's.
          Mail you write goes to Drafts and is never sent; say so when you have saved one.
          ${settings.extraRules}
          ${lib.optionalString drawings "Drawings and diagrams live in Excaliself (`mcp__drawings__`); a change to an existing drawing is a proposal the person applies there, so give them the drawing's link."}

          ${builtins.readFile ../pkgs/mneme/soul/IRON_RULES.md}
        '';
      in
        lib.mkMerge [
          (lib.mkIf (jellyfin && settings.media.jellyfinKeyGenerator == null) {
            clan.core.vars.generators."${name}-jellyfin" =
              keyPrompt "Jellyfin" "Dashboard -> API Keys; the tools only send read requests";
          })
          (lib.mkIf hass {
            clan.core.vars.generators."${name}-hass" =
              keyPrompt "Home Assistant long-lived access token" "a dedicated HA user -> Security -> Long-lived access tokens";
          })
          (lib.mkIf immich {
            clan.core.vars.generators."${name}-immich" =
              keyPrompt "Immich" "Account Settings -> API Keys; grant read permissions only";
          })
          (lib.mkIf drawings {
            clan.core.vars.generators."${name}-drawings" =
              keyPrompt "Excaliself access token" "signed in as the agent's person: Settings -> AI assistants -> New token";
          })
          {
            assertions = [
              {
                assertion = declared ? ${settings.model} && declared.${settings.model}.contextLength >= 64000;
                message = "roles.hermes.agents.${name}: model \"${settings.model}\" must be a roles.models entry with contextLength >= 64000 (Hermes refuses less at startup).";
              }
              {
                assertion = house != null && agentSettings.mcp.enable;
                message = "roles.hermes.agents.${name} needs roles.agent with mcp.enable = true on ${machine.name} and a principal whose exposeOn has ${settings.leg.hostAddress6}: its memory and document tools come from there.";
              }
            ];

            # Generated, never typed. Its own generator, so adding it rotates nothing else.
            clan.core.vars.generators."${name}-api" = {
              files."key".secret = true;
              files."key".restartUnits = restartUnits;
              runtimeInputs = [pkgs.openssl pkgs.coreutils];
              script = ''
                set -euo pipefail
                openssl rand -hex 32 | tr -d '\n' > "$out/key"
              '';
            };

            clanarchy.containers.${name} = {
              enable = true;
              mac = settings.mac;
              stateDirs = [
                {
                  path = settings.stateDir;
                  owner = settings.uid;
                  group = settings.uid;
                  mode = "2770";
                }
              ];
              secrets."hermes.env" =
                {
                  API_SERVER_KEY = {
                    file = keyGen.files."key".path;
                    required = true;
                  };
                }
                // lib.optionalAttrs jellyfin {
                  MEDIA_JELLYFIN_KEY = {
                    file = config.clan.core.vars.generators.${jellyfinGen}.files."key".path;
                    required = true;
                  };
                }
                // lib.optionalAttrs matrix {
                  MATRIX_PASSWORD = {
                    file = config.clan.core.vars.generators.${settings.matrix.passwordGenerator}.files.${settings.matrix.passwordFile}.path;
                    required = true;
                  };
                }
                // lib.optionalAttrs hass {
                  HASS_TOKEN = {
                    file = config.clan.core.vars.generators."${name}-hass".files."key".path;
                    required = true;
                  };
                }
                // lib.optionalAttrs immich {
                  MEDIA_IMMICH_KEY = {
                    file = config.clan.core.vars.generators."${name}-immich".files."key".path;
                    required = true;
                  };
                }
                // lib.optionalAttrs drawings {
                  DRAWINGS_TOKEN = {
                    file = config.clan.core.vars.generators."${name}-drawings".files."key".path;
                    required = true;
                  };
                };
              ula = [
                {
                  veth = settings.leg.veth;
                  inherit (settings.leg) hostAddress6 localAddress6;
                }
              ];
              bindMounts."/var/lib/hermes" = {
                hostPath = settings.stateDir;
                isReadOnly = false;
              };
              allowFrom =
                map (peer: {
                  inherit peer;
                  inherit (settings.api) port;
                })
                settings.api.allowFrom
                ++ [
                  {
                    peer = settings.leg.hostAddress6;
                    port = settings.api.legPort;
                  }
                ];

              config = {lib, ...}: {
                imports = [inputs.hermes-agent.nixosModules.default];
                time.timeZone = "Europe/Berlin";

                # The API server binds IPv4 only (Open WebUI uses it); mneme on the host reaches it
                # over the IPv6 leg through this proxy.
                systemd.sockets.hermes-api-leg = {
                  wantedBy = ["sockets.target"];
                  socketConfig = {
                    ListenStream = "[${settings.leg.localAddress6}]:${toString settings.api.legPort}";
                    FreeBind = true;
                  };
                };
                systemd.services.hermes-api-leg = {
                  requires = ["hermes-api-leg.socket"];
                  after = ["hermes-api-leg.socket"];
                  serviceConfig = {
                    ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd 127.0.0.1:${toString settings.api.port}";
                    DynamicUser = true;
                    PrivateTmp = true;
                  };
                };

                # The module creates the user; the ids must be the ones that own the state on zdata.
                users.users.hermes.uid = settings.uid;
                users.groups.hermes.gid = settings.uid;

                services.hermes-agent = {
                  enable = true;
                  stateDir = "/var/lib/hermes";
                  workingDirectory = "/var/lib/hermes/workspace";
                  environmentFiles = ["${secretsDir}/hermes.env"];
                  environment =
                    {
                      API_SERVER_ENABLED = "true";
                      # No plugin preflight: it fetches Nous's plugin catalog on every start. Plugins come from Nix.
                      HERMES_DISABLE_LAZY_INSTALLS = "1";
                      API_SERVER_HOST = "0.0.0.0";
                      API_SERVER_PORT = toString settings.api.port;
                    }
                    // lib.optionalAttrs matrix {
                      MATRIX_HOMESERVER = settings.matrix.homeserver;
                      MATRIX_USER_ID = settings.matrix.userId;
                      MATRIX_ALLOWED_USERS = lib.concatStringsSep "," settings.matrix.allowedUsers;
                      MATRIX_HOME_ROOM = settings.matrix.homeRoom;
                      MATRIX_E2EE_MODE = "optional";
                      # One stable device; on first start Hermes creates cross-signing keys, signs it
                      # and writes the recovery key here once (0600, never overwritten).
                      MATRIX_DEVICE_ID = "HERMESAGENT";
                      MATRIX_RECOVERY_KEY_OUTPUT_FILE = "/var/lib/hermes/matrix-recovery-key";
                    }
                    // lib.optionalAttrs (matrix && settings.matrix.freeResponseRooms != []) {
                      MATRIX_FREE_RESPONSE_ROOMS = lib.concatStringsSep "," settings.matrix.freeResponseRooms;
                    }
                    // lib.optionalAttrs (matrix && !settings.matrix.autoThread) {
                      MATRIX_AUTO_THREAD = "false";
                    }
                    // lib.optionalAttrs hass {
                      HASS_URL = settings.homeAssistant.url;
                      HASS_ENTITY_DENYLIST = lib.concatStringsSep "," settings.homeAssistant.denyEntities;
                    };
                  extraPlugins = lib.optional hass hassPlugin;
                  hermesHomeFiles."SOUL.md" = soul;
                  mcpServers =
                    {
                      house.url = "http://${host}:${toString house.port}/mcp";
                    }
                    // lib.optionalAttrs drawings {
                      # Hermes fills ${DRAWINGS_TOKEN} from its .env, and refuses to start the server
                      # while it is unset rather than send a literal placeholder.
                      drawings = {
                        url = "${settings.drawings.url}/api/mcp";
                        headers.Authorization = "Bearer \${DRAWINGS_TOKEN}";
                      };
                    }
                    // lib.optionalAttrs (jellyfin || immich) {
                      # Read-only Jellyfin and Immich tools. Hermes fills the key references from its .env.
                      media = {
                        command = "${mneme}/bin/mneme-media-mcp";
                        env =
                          lib.optionalAttrs jellyfin {
                            MEDIA_JELLYFIN_URL = settings.media.jellyfinUrl;
                            MEDIA_JELLYFIN_KEY = "\${MEDIA_JELLYFIN_KEY}";
                          }
                          // lib.optionalAttrs immich {
                            MEDIA_IMMICH_URL = settings.media.immichUrl;
                            MEDIA_IMMICH_KEY = "\${MEDIA_IMMICH_KEY}";
                          };
                      };
                    };
                  settings =
                    lib.optionalAttrs (settings.disabledToolsets != []) {
                      agent.disabled_toolsets = settings.disabledToolsets;
                    }
                    // {
                      model = {
                        default = settings.model;
                        provider = "custom";
                        base_url = "http://${host}:${toString inferencePort}/v1";
                        api_key = "sk-no-key-required";
                        context_length = declared.${settings.model}.contextLength;
                      };
                      # The container is the sandbox.
                      terminal.backend = "local";
                      approvals = {
                        # Only commands judged risky ask; `deny` below stays absolute. A plain chat
                        # API cannot deliver an approval prompt, so "manual" hangs there.
                        mode = "smart";
                        cron_mode = "deny";
                        deny = settings.denyCommands;
                      };
                      skills = {
                        write_approval = true;
                        # Bundled skills that compete with the house tools (calendar, mail): the model loaded
                        # google-workspace for "Was steht heute im Kalender?" and offered a Google OAuth setup.
                        # The two note skills would do the same for "schreib auf die Einkaufsliste".
                        disabled = ["google-workspace" "himalaya" "email-inbox-triage" "microsoft-office" "apple-notes" "obsidian"];
                      };
                      # Directory plugins are opt-in; no update checks against Nous's catalog.
                      plugins = {
                        enabled = lib.optional hass "homeassistant";
                        auto_update_check_hours = 0;
                      };
                      # Nothing leaves the house: no anonymous Nous identity, no hosted connectors (the
                      # model asked those for "Google calendar" instead of using the house's own tools),
                      # no catalog fetches.
                      nous.guest = false;
                      model_catalog.enabled = false;
                      tools = {
                        connectors.enabled = false;
                        # Every tool in the prompt: behind tool_search the model searched by vendor
                        # name and missed mcp__house__calendar_events.
                        tool_search.enabled = "off";
                      };
                    };
                };
              };
            };
          }
        ];
    in
      lib.mkMerge (lib.mapAttrsToList agentModule settings.agents);
  };
}
