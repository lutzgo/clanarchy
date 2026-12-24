# roles.agent: mneme, the household agent in front of llama-swap. It injects the
# constitution and memory, speaks Ollama's /api/chat to Home Assistant and OpenAI /v1
# to everything else. A host service: no address, MAC or Traefik router.
{
  lib,
  mkBridges,
}: {
  description = "mneme — the household agent daemon in front of llama-swap.";

  interface.options = {
    model = lib.mkOption {
      type = lib.types.str;
      example = "qwen3-coder-30b";
      description = ''
        The model mneme serves; must be a key of `roles.models` on this machine (asserted).
        Name the resident model: any other text model costs a GPU eviction per utterance.
      '';
    };

    upstream = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        OpenAI-compatible base URL including `/v1`. Empty means llama-swap on this machine.
      '';
    };

    mcp.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Serve mneme's own tools (memory, document and web search, images) over MCP at
        `/mcp` on the same port, for another agent on this host or behind `exposeOn`.
      '';
    };

    logLevel = lib.mkOption {
      type = lib.types.enum ["DEBUG" "INFO" "WARNING" "ERROR"];
      default = "INFO";
      description = ''
        DEBUG logs every translated request, including what the household said. Debugging only.
      '';
    };

    webSearch = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Give the agent a `web_search` tool backed by SearXNG.";
      };
      url = lib.mkOption {
        type = lib.types.str;
        default = "";
        example = "http://[fdca:fe94::2]:8888";
        description = ''
          SearXNG's base URL as reached from this host: the container end of the point-to-point
          leg, not its VLAN 90 address (that route hairpins through the UDM).
        '';
      };
    };

    # Paperless over the doc0 leg. A token file, not a token: ExecStart is world-readable.
    imageGen = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Give the agent a `generate_image` tool backed by ComfyUI. Every picture evicts the
          resident language model (about 15 s each way).
        '';
      };
      url = lib.mkOption {
        type = lib.types.str;
        default = "";
        example = "http://127.0.0.1:11434/upstream/comfyui";
        description = ''
          ComfyUI through llama-swap's `/upstream/comfyui` on loopback.
        '';
      };
      outputDir = lib.mkOption {
        type = lib.types.str;
        default = "";
        example = "/srv/state/mneme-images";
        description = ''
          Where finished PNGs are written (mode 0755). mneme does not serve them; the Traefik
          container serves this directory read-only under `publicBase`.
        '';
      };
      gid = lib.mkOption {
        type = lib.types.nullOr lib.types.int;
        default = null;
        description = ''
          Static gid of the `mneme-images` group, from allocations.nix. Every principal writes into
          `outputDir`, so the directory belongs to this group (2775) and not to one principal.
        '';
      };
      publicBase = lib.mkOption {
        type = lib.types.str;
        default = "";
        example = "https://ha.goclan.org/local/mneme";
        description = ''
          URL prefix `outputDir` is served at; must resolve off the LAN too.
        '';
      };
      checkpoint = lib.mkOption {
        type = lib.types.str;
        default = "sd_xl_base_1.0.safetensors";
        description = ''
          `filename` of a `roles.models` entry with `subdir = "checkpoints"`.
        '';
      };
      steps = lib.mkOption {
        type = lib.types.ints.positive;
        default = 25;
        description = "Sampler steps. 25 is SDXL's usual quality/time knee.";
      };
      width = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1024;
        description = "SDXL is trained at 1024; smaller degrades badly.";
      };
      height = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1024;
      };
      negative = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Negative prompt applied to every generation.";
      };
      timeoutSec = lib.mkOption {
        type = lib.types.ints.positive;
        default = 600;
        description = ''
          Ceiling on one generation; a first picture includes evicting the LLM and loading the
          checkpoint.
        '';
      };
    };

    readTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 600;
      description = ''
        Seconds to wait on a stalled upstream socket. Not a total timeout: llama-swap may load
        a 21 GiB model before the first token.
      '';
    };
    principals = lib.mkOption {
      default = {};
      description = ''
        One mneme per principal, each with only that person's logins. Each instance gets its own unit,
        user, port and wiki, so nothing one principal told the agent is readable by another's.
      '';
      type = lib.types.attrsOf (lib.types.submodule ({
        name,
        config,
        ...
      }: {
        options = {
          id = lib.mkOption {
            type = lib.types.str;
            default = "mneme-${name}";
            description = "Unit, user, group and vars prefix of this instance. lgo's is the original `mneme`.";
          };
          uid = lib.mkOption {
            type = lib.types.nullOr lib.types.int;
            default = null;
            description = "Static uid/gid of `id`, from machines/ernst/allocations.nix. Required with memory.enable (the wiki needs a stable owner).";
          };
          family = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "The household's shared agent, reached by anyone through voice: no ledger (asserted).";
          };
          hermesAgent = lib.mkOption {
            type = lib.types.str;
            default = "hermes";
            description = "roles.hermes agent that `hermes.url` points at; its `<name>-api` var is the key.";
          };
          port = lib.mkOption {
            type = lib.types.port;
            default = 11435;
            description = ''
              Loopback port mneme listens on.
            '';
          };

          exposeOn = lib.mkOption {
            default = [];
            description = ''
              Containers that may reach mneme, as point-to-point ULA peers (same shape as
              roles.inference.exposeOn). The consuming container must also declare the veth.
            '';
            type = lib.types.listOf (lib.types.submodule {
              options = {
                name = lib.mkOption {
                  type = lib.types.str;
                  example = "hass";
                  description = "Unit-name suffix; must be systemd-safe.";
                };
                address = lib.mkOption {
                  type = lib.types.str;
                  example = "fdca:fe93::1";
                  description = "The HOST end of the point-to-point link.";
                };
                allowedSource = lib.mkOption {
                  type = lib.types.str;
                  example = "fdca:fe93::2";
                  description = "The CONTAINER end — the only permitted peer.";
                };
              };
            });
          };

          mail = {
            host = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "fdca:fe98::2";
              description = "IMAP address for the mail tools (search, read, draft), offered over MCP only. Empty: none.";
            };
            tlsName = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "Name the IMAP certificate is verified against.";
            };
            user = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "Mailbox login.";
            };
            senderName = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "Display name on drafts.";
            };
            passwordFile = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "Host path of the mailbox password; handed to mneme as a systemd credential, never to the agent.";
            };
            accountKey = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "sarinah";
              description = ''
                Instead of `passwordFile`: prompt for the mailbox password in a generator of this
                principal's own (`<id>-mail`) and check it against `mail-accounts/<key>.hash`, so a
                typo fails at `clan vars generate` and not at the first IMAP login. `mail-accounts`
                itself is not touched: adding a file there would re-prompt every mailbox.
              '';
            };
          };

          hermes.url = lib.mkOption {
            type = lib.types.str;
            default = "";
            example = "http://[fdca:fe97::2]:8643";
            description = "Hermes API on its leg, for the voice tool `hand_to_hermes`. The key is the `hermes-api` var. Empty: none.";
          };

          finance = {
            url = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "http://[fdca:fe9a::2]";
              description = "Firefly III base URL for the finance tools (read, record), offered over MCP only. Prompts for a personal access token. Empty: none.";
            };
            hostHeader = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "Host header to send when the server is reached by address.";
            };
          };

          calendar = {
            url = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "http://[fdca:fe99::2]/remote.php/dav/";
              description = "CalDAV URL for the calendar and task tools, offered over MCP only. Prompts for an app password. Empty: none.";
            };
            hostHeader = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "Host header to send when the server is reached by address.";
            };
            user = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "CalDAV login.";
            };
            passwordGenerator = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "nextcloud-go-password";
              description = ''
                Clan vars generator whose `password` file is the login's password, for an account this
                repository provisions itself. Empty: prompt for an app password in `<id>-caldav`.
              '';
            };
            readOnly = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [];
              description = "Calendar or task list names the tools never write (e.g. one owned by a sync job).";
            };
            notesAndFiles = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Also offer Nextcloud Notes (list, read, add, append — never edit or delete) and read-only
                Files tools (search, read text files), over MCP only, with the same login. Needs the
                Notes app on that Nextcloud.
              '';
            };
            collective = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "GoFamily";
              description = ''
                Name of a Nextcloud collective used as the household's shared memory, with the same
                login (which must be a member). Its page list goes into every turn, and the agent
                can search, read and write its pages (voice and MCP). Empty: none.
              '';
            };
            collectiveInboxOnly = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Shared memory is read-only except for dated notes appended to its `Inbox` page.
              '';
            };
          };

          memory = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Give the agent a git-versioned markdown wiki it can read and write. Creates a
                repository on zdata and four tools that write to it.
              '';
            };
            stateDir = lib.mkOption {
              type = lib.types.path;
              default = "/srv/state/${config.id}";
              description = ''
                Parent of the wiki. On /srv/state so it is snapshotted: what the household told the
                agent cannot be re-acquired.
              '';
            };
            contextBudget = lib.mkOption {
              type = lib.types.ints.positive;
              default = 6000;
              description = ''
                Characters (not tokens) of constitution plus memory injected into every turn.
                6000 is roughly 1500 tokens.
              '';
            };
            staleDays = lib.mkOption {
              type = lib.types.ints.positive;
              default = 180;
              description = ''
                `mneme-lint` reports pages untouched for longer than this.  It
                never deletes anything — this module removes no facts.
              '';
            };
          };

          documents = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Give the agent `document_search` and `document_read` over the scanned paper archive.
                The token's account is read-only by construction (four `view_*` permissions).
              '';
            };
            url = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "http://[fdca:fe95::2]:28981";
              description = ''
                Paperless's base URL as reached from this host: the container end of the `doc0` leg.
              '';
            };
            tokenGenerator = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "paperless-mneme-token";
              description = ''
                Clan vars generator whose `token` file holds the Paperless API token. The path is
                resolved by clan, so a change of its secret layout cannot leave it stale. Takes
                precedence over `tokenFile`.
              '';
            };
            tokenFile = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "/run/secrets/vars/per-machine/ernst/paperless-mneme-token/token";
              description = ''
                File holding the Paperless API token, read once at startup. A path, not a value:
                the unit's flags are world-readable.
              '';
            };
            tag = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "Familie";
              description = ''
                Only documents carrying this Paperless tag are searched or read. Enforced by mneme,
                not by Paperless: any account with view_document sees every unowned document. Fails
                closed (an unknown tag means no documents). Empty: no limit.
              '';
            };
            write = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Also offer Hermes (MCP only, never the voice loop) `document_update` and
                `document_vocabulary`: correct a document's title, correspondent, type, date and tags.
                No delete, no upload, no new tags or types, and never an access tag: every
                `documents.tag` of any principal is protected automatically. The token's account
                needs `change_document` and `add_correspondent` (paperless.nix grants them to
                `mneme`). Not for a principal limited to a tag.
              '';
            };
          };
        };
      }));
    };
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
      mneme = pkgs.callPackage ../pkgs/mneme {};
      shared = settings;

      inferencePort =
        roles.inference.machines.${machine.name}.settings.port or 11434;
      upstream =
        if settings.upstream != ""
        then settings.upstream
        else "http://127.0.0.1:${toString inferencePort}/v1";

      declared =
        roles.models.machines.${machine.name}.settings.models or {};

      # Every tag some principal is limited to decides who may read a document, so no principal's
      # correction tools may add or remove it.
      accessTags =
        lib.unique (lib.filter (t: t != "")
          (lib.mapAttrsToList (_: q: q.documents.tag or "") settings.principals));

      # One instance per principal. `settings` below is the shared options overlaid with the
      # principal's own, so the body reads as it did with a single instance.
      principalModule = name: p: let
        settings = shared // p;
        inherit (p) id;
        unit = "${id}.service";

        docTokenFile =
          if settings.documents.tokenGenerator != ""
          then config.clan.core.vars.generators.${settings.documents.tokenGenerator}.files."token".path
          else settings.documents.tokenFile;
        mailPasswordFile =
          if settings.mail.accountKey != ""
          then config.clan.core.vars.generators."${id}-mail".files."password".path
          else settings.mail.passwordFile;

        calendarPasswordFile =
          if settings.calendar.passwordGenerator != ""
          then config.clan.core.vars.generators.${settings.calendar.passwordGenerator}.files."password".path
          else config.clan.core.vars.generators."${id}-caldav".files."app-password".path;

        mem = settings.memory;
        wikiDir = "${mem.stateDir}/wiki";

        # Static uid: the wiki is a git repository on zdata and needs a stable owner.
        inherit (p) uid;
      in
        lib.mkMerge [
          {
            assertions = [
              {
                assertion = !mem.enable || uid != null;
                message = "roles.agent.principals.${name}: memory.enable needs a static `uid` (allocations.nix).";
              }
              {
                assertion = !p.family || settings.finance.url == "";
                message = "roles.agent.principals.${name} is the family agent (voice, unknown speaker): it gets no finance tools.";
              }
              {
                assertion = !settings.documents.write || (settings.documents.enable && settings.mcp.enable && settings.documents.tag == "" && !p.family);
                message = "roles.agent.principals.${name}: documents.write needs documents.enable and mcp.enable, and is never for the family agent or a principal limited to a tag.";
              }
              {
                assertion = !p.family || !settings.documents.enable || settings.documents.tag != "";
                message = "roles.agent.principals.${name} is the family agent: its documents need a `documents.tag`.";
              }
              {
                assertion = settings.mail.host == "" || (settings.mail.passwordFile != "") != (settings.mail.accountKey != "");
                message = "roles.agent.principals.${name}: mail needs exactly one of mail.passwordFile and mail.accountKey.";
              }
              {
                assertion = settings.calendar.collective == "" || settings.calendar.url != "";
                message = "roles.agent.principals.${name}: calendar.collective uses the calendar's Nextcloud login, so it needs calendar.url.";
              }
            ];

            # A Nextcloud app password (revocable on its own), kept by mneme, never by the agent.
            clan.core.vars.generators."${id}-caldav" = lib.mkIf (settings.calendar.url != "" && settings.calendar.passwordGenerator == "") {
              files."app-password" = {
                secret = true;
                restartUnits = [unit];
              };
              prompts."app-password" = {
                description = "Nextcloud app password of ${settings.calendar.user} for the agent's calendar tools (Settings -> Security -> Devices & sessions)";
                type = "hidden";
              };
              runtimeInputs = [pkgs.coreutils];
              script = ''
                set -euo pipefail
                pw=$(tr -d '\n' < "$prompts/app-password")
                [ -n "$pw" ] || { echo "empty app password" >&2; exit 1; }
                printf '%s' "$pw" > "$out/app-password"
              '';
            };

            # The person types their own mailbox password; it must match what the mail server has.
            clan.core.vars.generators."${id}-mail" = lib.mkIf (settings.mail.host != "" && settings.mail.accountKey != "") {
              dependencies = ["mail-accounts"];
              files."password" = {
                secret = true;
                restartUnits = [unit];
              };
              prompts."password" = {
                description = "Password of ${settings.mail.user} (the one the mail server already has), for the agent's mail tools";
                type = "hidden";
              };
              runtimeInputs = [pkgs.coreutils pkgs.perl];
              script = ''
                set -euo pipefail
                pw=$(tr -d '\n' < "$prompts/password")
                hash=$(tr -d '\n' < "$in/mail-accounts/${settings.mail.accountKey}.hash")
                # perl's crypt() is libxcrypt's, which verifies the yescrypt hash mkpasswd wrote.
                if ! perl -e 'exit(crypt($ARGV[0], $ARGV[1]) eq $ARGV[1] ? 0 : 1)' "$pw" "$hash"; then
                  echo "That is not the password of ${settings.mail.user} (it does not match mail-accounts/${settings.mail.accountKey}.hash)." >&2
                  exit 1
                fi
                printf '%s' "$pw" > "$out/password"
              '';
            };

            clan.core.vars.generators."${id}-firefly" = lib.mkIf (settings.finance.url != "") {
              files."token" = {
                secret = true;
                restartUnits = [unit];
              };
              prompts."token" = {
                description = "Firefly III personal access token for the agent's finance tools (person icon -> OAuth-Token)";
                type = "hidden";
              };
              runtimeInputs = [pkgs.coreutils];
              script = ''
                set -euo pipefail
                t=$(tr -d '\n' < "$prompts/token")
                [ -n "$t" ] || { echo "empty token" >&2; exit 1; }
                printf '%s' "$t" > "$out/token"
              '';
            };

            systemd.services.${id} = {
              description = "mneme — household agent daemon";
              wantedBy = ["multi-user.target"];
              # Ordering only: /api/tags and /healthz must answer without llama-swap (HA's config flow).
              after =
                ["network.target" "llama-swap.service"]
                ++ lib.optional mem.enable "${id}-dirs.service"
                ++ lib.optional settings.imageGen.enable "mneme-images-dirs.service";
              # Blocking: without the wiki every memory tool fails per call.
              requires =
                lib.optional mem.enable "${id}-dirs.service"
                ++ lib.optional settings.imageGen.enable "mneme-images-dirs.service";

              path = lib.optional mem.enable pkgs.git;

              serviceConfig = {
                LoadCredential =
                  lib.optional (settings.mail.host != "") "mail-password:${mailPasswordFile}"
                  # A credential, not the path: systemd reads it as root, so several principals can
                  # share the one token file whatever its owner.
                  ++ lib.optional settings.documents.enable "documents-token:${docTokenFile}"
                  ++ lib.optional (settings.calendar.url != "") "calendar-password:${calendarPasswordFile}"
                  ++ lib.optional (settings.finance.url != "")
                  "finance-token:${config.clan.core.vars.generators."${id}-firefly".files."token".path}"
                  ++ lib.optional (settings.hermes.url != "")
                  "hermes-key:${config.clan.core.vars.generators."${p.hermesAgent}-api".files."key".path}";
                ExecStart = lib.concatStringsSep " " ([
                    (lib.getExe mneme)
                    "--listen 127.0.0.1"
                    "--port ${toString settings.port}"
                    "--upstream ${upstream}"
                    "--model ${settings.model}"
                    "--soul-dir ${mneme}/${mneme.soulSubdir}"
                    "--read-timeout ${toString settings.readTimeout}"
                    "--log-level ${settings.logLevel}"
                  ]
                  ++ lib.optional settings.mcp.enable "--mcp"
                  ++ lib.optionals (settings.mail.host != "") [
                    "--mail-host ${settings.mail.host}"
                    "--mail-tls-name ${settings.mail.tlsName}"
                    "--mail-user ${settings.mail.user}"
                    "--mail-password-file %d/mail-password"
                    "--mail-sender-name ${lib.escapeShellArg settings.mail.senderName}"
                  ]
                  ++ lib.optionals (settings.hermes.url != "") [
                    "--hermes-url ${settings.hermes.url}"
                    "--hermes-key-file %d/hermes-key"
                  ]
                  ++ lib.optionals (settings.finance.url != "") [
                    "--finance-url ${settings.finance.url}"
                    "--finance-token-file %d/finance-token"
                    "--finance-host-header ${settings.finance.hostHeader}"
                  ]
                  ++ lib.optionals (settings.calendar.url != "") [
                    "--calendar-url ${settings.calendar.url}"
                    "--calendar-user ${settings.calendar.user}"
                    "--calendar-password-file %d/calendar-password"
                    "--calendar-host-header ${settings.calendar.hostHeader}"
                    "--calendar-read-only ${lib.escapeShellArg (lib.concatStringsSep "," settings.calendar.readOnly)}"
                  ]
                  ++ lib.optionals (settings.calendar.url != "" && settings.calendar.notesAndFiles) [
                    "--nextcloud-notes-files"
                  ]
                  ++ lib.optionals (settings.calendar.url != "" && settings.calendar.collective != "") (
                    ["--collective ${lib.escapeShellArg settings.calendar.collective}"]
                    ++ lib.optional settings.calendar.collectiveInboxOnly "--collective-inbox-only"
                  )
                  ++ lib.optionals mem.enable [
                    "--wiki ${wikiDir}"
                    "--context-budget ${toString mem.contextBudget}"
                  ]
                  ++ lib.optionals settings.webSearch.enable [
                    "--search-url ${settings.webSearch.url}"
                  ]
                  ++ lib.optionals settings.documents.enable [
                    "--documents-url ${settings.documents.url}"
                    "--documents-token-file %d/documents-token"
                  ]
                  ++ lib.optional (settings.documents.enable && settings.documents.tag != "")
                  "--documents-tag ${lib.escapeShellArg settings.documents.tag}"
                  ++ lib.optionals (settings.documents.enable && settings.documents.write) [
                    "--documents-write"
                    "--documents-protected-tags ${lib.escapeShellArg (lib.concatStringsSep "," accessTags)}"
                  ]
                  ++ lib.optionals settings.imageGen.enable [
                    "--image-url ${settings.imageGen.url}"
                    "--image-output-dir ${settings.imageGen.outputDir}"
                    "--image-public-base ${settings.imageGen.publicBase}"
                    "--image-checkpoint ${settings.imageGen.checkpoint}"
                    "--image-steps ${toString settings.imageGen.steps}"
                    "--image-width ${toString settings.imageGen.width}"
                    "--image-height ${toString settings.imageGen.height}"
                    "--image-timeout ${toString settings.imageGen.timeoutSec}"
                  ]
                  ++ lib.optionals
                  (settings.imageGen.enable && settings.imageGen.negative != "")
                  ["--image-negative '${settings.imageGen.negative}'"]);
                Restart = "on-failure";
                RestartSec = "5s";

                # Static when it keeps a wiki, dynamic when it keeps nothing.
                DynamicUser = !mem.enable;
                User = lib.mkIf mem.enable id;
                Group = lib.mkIf mem.enable id;
                SupplementaryGroups = lib.optional settings.imageGen.enable "mneme-images";
                # The wiki is the one path outside the store it may write.
                ReadWritePaths =
                  lib.optional mem.enable mem.stateDir
                  ++ lib.optional settings.imageGen.enable settings.imageGen.outputDir;
                NoNewPrivileges = true;
                PrivateDevices = true;
                PrivateTmp = true;
                ProtectSystem = "strict";
                ProtectHome = true;
                CapabilityBoundingSet = [""];
                AmbientCapabilities = [""];
                RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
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
                MemoryDenyWriteExecute = true;
                RemoveIPC = true;
                UMask = "0077";

                # Loopback plus the peers its tools call, derived from the tool URLs.
                # A missing peer shows as a tool timeout, not a refusal.
                IPAddressDeny = "any";
                IPAddressAllow = let
                  # POSIX bracket expressions: builtins.match is ERE and rejects \[.
                  # Throws on an unparsable URL: a silent null would leave the tool blocked.
                  hostOfUrl = what: url: let
                    m = builtins.match "https?://[[]([^]]+)[]].*" url;
                  in
                    if m == null
                    then
                      throw ''
                        local-ai: roles.agent ${what}.url is ${url}, which has
                        no bracketed IPv6 literal for a host, so mneme's egress
                        filter cannot be derived from it.

                        mneme runs under IPAddressDeny=any. A peer that is not
                        in IPAddressAllow is DROPPED, and the tool times out
                        rather than failing — which the model reports as the
                        service being unavailable.

                        Use the container end of a point-to-point leg
                        (http://[fdca:feNN::2]:PORT), or widen IPAddressAllow
                        here deliberately and say why.
                      ''
                    else "${builtins.head m}/128";
                  peers =
                    []
                    ++ lib.optional settings.webSearch.enable
                    (hostOfUrl "webSearch" settings.webSearch.url)
                    ++ lib.optional settings.documents.enable
                    (hostOfUrl "documents" settings.documents.url)
                    ++ lib.optional (settings.mail.host != "") "${settings.mail.host}/128"
                    ++ lib.optional (settings.calendar.url != "")
                    (hostOfUrl "calendar" settings.calendar.url)
                    ++ lib.optional (settings.finance.url != "")
                    (hostOfUrl "finance" settings.finance.url)
                    ++ lib.optional (settings.hermes.url != "")
                    (hostOfUrl "hermes" settings.hermes.url);
                in
                  ["localhost"] ++ peers;
              };
            };

            users.users.${id} = lib.mkIf mem.enable {
              inherit uid;
              isSystemUser = true;
              group = id;
              home = mem.stateDir;
              createHome = false;
              description = "Household agent memory (mneme)";
            };
            users.groups.${id} = lib.mkIf mem.enable {gid = uid;};

            # A guard unit, not tmpfiles: writing before zdata is mounted lands on the root pool and is lost.
            systemd.services."${id}-dirs" = lib.mkIf mem.enable {
              description = "Prepare and verify mneme's memory on zdata";
              wantedBy = ["multi-user.target"];
              after = ["srv-state.mount"];
              requires = ["srv-state.mount"];
              before = [unit];
              requiredBy = [unit];
              path = [pkgs.git pkgs.util-linux pkgs.coreutils];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
              };
              script = ''
                set -euo pipefail

                # findmnt on the PARENT: --target on a leaf that does not exist
                # yet returns nothing, which would read as "wrong dataset".
                src=$(findmnt --noheadings --output SOURCE --target /srv/state || true)
                if [ "$src" != "zdata/state" ]; then
                  echo "mneme-dirs: /srv/state is '$src', expected 'zdata/state'." >&2
                  echo "Refusing to write the memory wiki onto the root pool," >&2
                  echo "where a rollback would silently discard it. Fix with:" >&2
                  echo "  zfs create -o recordsize=128K -o exec=on \\" >&2
                  echo "    -o com.sun:auto-snapshot=true zdata/state" >&2
                  exit 1
                fi

                install -d -o ${toString uid} -g ${toString uid} -m 0750 ${mem.stateDir}
                install -d -o ${toString uid} -g ${toString uid} -m 0750 ${wikiDir}

                # git init is idempotent and this is the only place it happens,
                # so a wiki cannot exist without being a repository — which is
                # the whole audit story.
                if [ ! -d ${wikiDir}/.git ]; then
                  git -C ${wikiDir} init -q -b main
                  git -C ${wikiDir} config user.name mneme
                  git -C ${wikiDir} config user.email mneme@goclan.org
                fi
                for d in ${lib.concatStringsSep " " ["00-core" "01-people" "02-devices" "03-routines" "04-facts"]}; do
                  install -d -o ${toString uid} -g ${toString uid} -m 0750 ${wikiDir}/"$d"
                done
                chown -R ${toString uid}:${toString uid} ${wikiDir}
              '';
            };

            # Nightly lint. A failure surfaces through the generic SystemdUnitFailed alert.
            systemd.services."${id}-lint" = lib.mkIf mem.enable {
              description = "Rebuild mneme's memory index and report problems";
              after = ["${id}-dirs.service"];
              requires = ["${id}-dirs.service"];
              path = [pkgs.git];
              serviceConfig = {
                Type = "oneshot";
                User = id;
                Group = id;
                ExecStart = lib.concatStringsSep " " [
                  "${mneme}/bin/mneme-lint"
                  "--wiki ${wikiDir}"
                  "--stale-days ${toString mem.staleDays}"
                ];
                ReadWritePaths = [mem.stateDir];
                NoNewPrivileges = true;
                PrivateDevices = true;
                ProtectSystem = "strict";
                ProtectHome = true;
                IPAddressDeny = "any"; # it reads files; it needs no network
              };
            };

            systemd.timers."${id}-lint" = lib.mkIf mem.enable {
              description = "Nightly mneme memory lint";
              wantedBy = ["timers.target"];
              timerConfig = {
                OnCalendar = "daily";
                RandomizedDelaySec = "30m";
                Persistent = true;
              };
            };
          }

          (mkBridges {
            inherit pkgs;
            unit = "${id}-bridge";
            what = "mneme";
            targetPort = settings.port;
            bridges = settings.exposeOn;
            extraAfter = [unit];
          })
        ];
    in
      lib.mkMerge ([
          {
            assertions = [
              {
                assertion = declared == {} || declared ? ${settings.model};
                message = ''
                  @clanarchy/local-ai: roles.agent on ${machine.name} serves
                  "${settings.model}", which is not a key of roles.models on
                  that machine.  Declared: ${
                    lib.concatStringsSep ", " (lib.attrNames declared)
                  }.
                '';
              }
            ];
            environment.systemPackages = [mneme];
          }
          (lib.mkIf settings.imageGen.enable {
            assertions = [
              {
                assertion = settings.imageGen.gid != null;
                message = "roles.agent on ${machine.name}: imageGen needs imageGen.gid (allocations.nix); the picture directory belongs to that group.";
              }
            ];
            users.groups.mneme-images.gid = settings.imageGen.gid;
            # The pictures directory is shared by every principal. A guard unit, like the wiki's:
            # writing before zdata is mounted lands on the root pool and is lost.
            systemd.services.mneme-images-dirs = {
              description = "Prepare mneme's shared picture directory on zdata";
              after = ["srv-state.mount"];
              requires = ["srv-state.mount"];
              path = [pkgs.coreutils];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
              };
              script = ''
                install -d -o root -g mneme-images -m 2775 ${settings.imageGen.outputDir}
                chown root:mneme-images ${settings.imageGen.outputDir}
                chmod 2775 ${settings.imageGen.outputDir}
              '';
            };
          })
        ]
        ++ lib.mapAttrsToList principalModule settings.principals);
  };
}
