# roles.webui: Open WebUI in an nspawn container on the services VLAN.
{lib, ...}: {
  description = "Open WebUI on VLAN 90 behind Traefik + Authelia, talking only to llama-swap.";

  interface.options = {
    mac = lib.mkOption {
      type = lib.types.str;
      example = "02:00:00:90:00:0f";
      description = ''
        Container eth0 MAC, from machines/ernst/allocations.nix. The UDM DHCP reservation keys
        on it and must lie inside the 10.0.90.6-.254 pool.
      '';
    };
    uid = lib.mkOption {
      type = lib.types.int;
      description = "Static uid/gid, allocated in machines/ernst/allocations.nix.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Open WebUI's listener inside the container.";
    };
    stateDir = lib.mkOption {
      type = lib.types.path;
      default = "/srv/state/open-webui";
      description = "Bind-mounted to /var/lib/open-webui. On zdata, invariant #7.";
    };
    hostName = lib.mkOption {
      type = lib.types.str;
      example = "chat.goclan.org";
      description = ''
        Public hostname. Needs a Technitium record before deploy, and an entry in
        `protectedHosts` in machines/ernst/containers/ingress-policy.nix (else Authelia answers
        403 after a successful login).
      '';
    };
    proxyAddress = lib.mkOption {
      type = lib.types.str;
      default = "10.0.90.12";
      description = ''
        Traefik's address; the container firewall permits only this.
      '';
    };
    inferenceAddress = lib.mkOption {
      type = lib.types.str;
      example = "fdca:fe91::1";
      description = ''
        Host end of this container's point-to-point veth, where llama-swap is reachable.
      '';
    };
    oidc = {
      enable = lib.mkEnableOption "OIDC login against Authelia";
      issuerUrl = lib.mkOption {
        type = lib.types.str;
        default = "https://auth.goclan.org";
        description = "Authelia's issuer. `/.well-known/openid-configuration` is derived from it.";
      };
      clientId = lib.mkOption {
        type = lib.types.str;
        default = "open-webui";
        description = "Must match the client_id in machines/ernst/containers/authelia.nix.";
      };
    };
    speechUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "OpenAI-shaped STT base URL, normally llama-swap. Null disables voice input.";
    };

    # Web search.
    agentUrl = lib.mkOption {
      type = lib.types.str;
      default = "";
      example = "http://10.0.90.34:8642/v1";
      description = "Hermes's OpenAI-compatible API as this container reaches it. Adds it as a second connection (model `hermes-agent`), keyed with the `hermes-api` var. Empty: off.";
    };
    searchUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "http://10.0.90.24:8888/search";
      description = ''
        SearXNG's search endpoint (`SEARXNG_QUERY_URL`); null disables web search. Must include
        the `/search` path and no `<query>` placeholder.
      '';
    };

    searchResultCount = lib.mkOption {
      type = lib.types.ints.positive;
      default = 5;
      description = ''
        `WEB_SEARCH_RESULT_COUNT`: results put in front of the model. A context budget.
      '';
    };

    searchFetchesPages = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether Open WebUI fetches the full text of each result page instead of passing
        SearXNG's snippets. False keeps SearXNG the only process with outbound access and keeps
        results inside the context window; the model then sees title, URL and snippet only.
        Turning it on widens egress.
      '';
    };

    searchEmbedsResults = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether results go through the embedding path. False: embedding would download an
        unpinned model from HuggingFace at runtime.
      '';
    };
    imageUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        ComfyUI base URL; null disables image generation. Through llama-swap it must carry the
        `/upstream/<model>` prefix.
      '';
    };

    # Image settings live here, not in the UI: with ENABLE_PERSISTENT_CONFIG=False a UI value
    # is reverted at the next restart. An empty model name asks ComfyUI for a missing checkpoint.
    imageModel = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "sd_xl_base_1.0.safetensors";
      description = ''
        `IMAGE_GENERATION_MODEL`: checkpoint filename. Required with `imageUrl` and asserted
        against `roles.models` entries with `subdir = "checkpoints"`.
      '';
    };

    imageSize = lib.mkOption {
      type = lib.types.str;
      default = "1024x1024";
      description = ''
        `IMAGE_SIZE`. 1024x1024 for SDXL; it degrades at Open WebUI's 512x512 default.
      '';
    };

    imageWorkflowNodes = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      description = ''
        `COMFYUI_WORKFLOW_NODES`: which workflow node each parameter is written into. Empty,
        nothing is substituted and ComfyUI answers 400. The ids are those of Open WebUI's
        bundled workflow (3 KSampler, 4 CheckpointLoaderSimple, 5 EmptyLatentImage,
        6/7 CLIPTextEncode, 8 VAEDecode, 9 SaveImage); replacing the workflow means replacing
        this list in the same change.
      '';
      default = [
        {
          type = "model";
          key = "ckpt_name";
          node_ids = ["4"];
        }
        {
          type = "prompt";
          key = "text";
          node_ids = ["6"];
        }
        {
          type = "negative_prompt";
          key = "text";
          node_ids = ["7"];
        }
        {
          type = "width";
          key = "width";
          node_ids = ["5"];
        }
        {
          type = "height";
          key = "height";
          node_ids = ["5"];
        }
        {
          type = "n";
          key = "batch_size";
          node_ids = ["5"];
        }
        {
          type = "steps";
          key = "steps";
          node_ids = ["3"];
        }
        # `seed` has no fallback key upstream: omitting it is a KeyError.
        {
          type = "seed";
          key = "seed";
          node_ids = ["3"];
        }
      ];
    };

    imageSteps = lib.mkOption {
      type = lib.types.ints.positive;
      default = 20;
      description = ''
        `IMAGE_STEPS`, written into the KSampler. 20 matches the bundled workflow.
      '';
    };

    # Image editing (img2img): a separate Open WebUI subsystem with its own model and workflow.
    imageEditEnable = lib.mkEnableOption ''
      image editing (img2img): upload a picture with a prompt and transform it, on the same
      ComfyUI over the same bridge
    '';

    imageEditWorkflow = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
      description = ''
        The img2img workflow as a ComfyUI prompt graph; Open WebUI ships no default. It is the
        generation graph with LoadImage -> rescale -> VAEEncode as the latent source.
        `denoise` 0.75 transforms the subject and keeps the composition. The output size is the
        input's, so `IMAGE_EDIT_SIZE` stays unset.
      '';
      default = {
        "3" = {
          inputs = {
            seed = 0;
            steps = 20;
            cfg = 7;
            sampler_name = "dpmpp_2m";
            scheduler = "karras";
            denoise = 0.75;
            model = ["4" 0];
            positive = ["6" 0];
            negative = ["7" 0];
            # The one edge that differs from the generation graph.
            latent_image = ["11" 0];
          };
          class_type = "KSampler";
        };
        "4" = {
          inputs.ckpt_name = "model.safetensors";
          class_type = "CheckpointLoaderSimple";
        };
        "6" = {
          inputs = {
            text = "Prompt";
            clip = ["4" 1];
          };
          class_type = "CLIPTextEncode";
        };
        "7" = {
          inputs = {
            text = "";
            clip = ["4" 1];
          };
          class_type = "CLIPTextEncode";
        };
        "8" = {
          inputs = {
            samples = ["3" 0];
            vae = ["4" 2];
          };
          class_type = "VAEDecode";
        };
        "9" = {
          inputs = {
            filename_prefix = "ComfyUI";
            images = ["8" 0];
          };
          class_type = "SaveImage";
        };
        "10" = {
          inputs.image = "example.png";
          class_type = "LoadImage";
        };
        # Rescale to 1 MP before encoding: a phone photo otherwise asks for 42 GiB and fails silently
        # (the reply simply has no picture).
        "12" = {
          inputs = {
            image = ["10" 0];
            upscale_method = "lanczos";
            megapixels = 1.0;
            resolution_steps = 64;
          };
          class_type = "ImageScaleToTotalPixels";
        };
        "11" = {
          # pixels come from the rescale (12), never straight from LoadImage (10).
          inputs = {
            pixels = ["12" 0];
            vae = ["4" 2];
          };
          class_type = "VAEEncode";
        };
      };
    };

    imageEditWorkflowNodes = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      description = ''
        `IMAGES_EDIT_COMFYUI_WORKFLOW_NODES`. Do not map `steps` (the edit payload has none, so
        it would write null) or `width`/`height` (no EmptyLatentImage). `image` is a list,
        indexed by position.
      '';
      default = [
        {
          type = "model";
          key = "ckpt_name";
          node_ids = ["4"];
        }
        {
          type = "prompt";
          key = "text";
          node_ids = ["6"];
        }
        {
          type = "image";
          key = "image";
          node_ids = ["10"];
        }
        {
          type = "seed";
          key = "seed";
          node_ids = ["3"];
        }
      ];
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
      oidcGen = config.clan.core.vars.generators.authelia-oidc-openwebui;

      # Derived from the container name `openwebui`, not the service name `open-webui`.
      secretsDir = "${config.clanarchy.containerDefaults.secretsRoot}/openwebui-secrets";
      vethName = "vb-openwebui";
      # The veth name is host-global and must be unique across all containers on the machine;
      # a duplicate silently leaves one container without its leg (networking.nix asserts this).
      aiVeth = "ai1";
      aiHost = settings.inferenceAddress;
      aiCont = "fdca:fe91::2";
      swapUrl = "http://[${aiHost}]:11434";

      # Only checkpoints declared with subdir = "checkpoints" are visible to ComfyUI's loader.
      declaredCheckpoints =
        lib.mapAttrsToList (_: m: m.filename)
        (lib.filterAttrs (_: m: m.subdir == "checkpoints")
          (roles.models.machines.${machine.name}.settings.models or {}));
    in {
      assertions = lib.optionals (settings.imageUrl != null) [
        {
          assertion = settings.imageModel != null;
          message = ''
            @clanarchy/local-ai: ${machine.name} sets roles.webui…imageUrl
            but not imageModel.

            Open WebUI's IMAGE_GENERATION_MODEL defaults to the EMPTY
            STRING, and its bundled ComfyUI workflow substitutes that into
            a CheckpointLoaderSimple.  So image generation would appear
            enabled in the UI and fail inside ComfyUI on every request,
            with nothing on the Open WebUI side saying why.

            Set it to a checkpoint declared in roles.models with
            `subdir = "checkpoints"`, e.g. "sd_xl_base_1.0.safetensors".
          '';
        }
        {
          assertion =
            settings.imageModel
            == null
            || lib.elem settings.imageModel declaredCheckpoints;
          message = ''
            @clanarchy/local-ai: ${machine.name} sets
            roles.webui…imageModel = "${toString settings.imageModel}",
            which is not a checkpoint this machine declares.

            Declared with `subdir = "checkpoints"` in roles.models:
              ${
              if declaredCheckpoints == []
              then "(none — declare one before enabling image generation)"
              else lib.concatStringsSep "\n  " declaredCheckpoints
            }

            A model is fetched, hash-verified and offered to ComfyUI from
            ONE attrset; naming something else here is the same class of
            mistake as an ollama tag that never existed, which sat in a
            restart loop for months.  Caught at build time rather than as
            a failed image request three layers away.
          '';
        }
      ];

      # Its own generator: adding a file to an existing one rotates every other secret in it.
      # The digest and the plaintext must come from one run.
      clan.core.vars.generators.authelia-oidc-openwebui = {
        files."openwebui-client-secret".secret = true;
        files."openwebui-client-secret-digest".secret = true;
        files."openwebui-client-secret-digest".restartUnits = ["authelia-secrets.service" "container@authelia.service"];
        # The staging unit is named after the container (`openwebui-secrets`); a wrong name here is silent.
        files."openwebui-client-secret".restartUnits = ["openwebui-secrets.service" "container@openwebui.service"];

        runtimeInputs = [pkgs.authelia pkgs.gnused pkgs.coreutils];
        script = ''
          set -euo pipefail
          secret=$(authelia crypto rand --length 72 --charset alphanumeric \
                     | sed -n 's/^Random Value: //p' | tr -d '\n')
          [ -n "$secret" ] || { echo "  ✗ no client secret produced" >&2; exit 1; }
          printf '%s' "$secret" > "$out/openwebui-client-secret"

          digest=$(authelia crypto hash generate pbkdf2 --variant sha512 --password "$secret" \
                     | sed -n 's/^Digest: //p')
          [ -n "$digest" ] || { echo "  ✗ no digest produced" >&2; exit 1; }
          printf '%s' "$digest" > "$out/openwebui-client-secret-digest"
        '';
      };

      clanarchy.containers.openwebui = {
        enable = true;
        mac = settings.mac;

        # No uid pin: users.users.open-webui in the container declares the user in full.

        # An ordered unit, not tmpfiles: a tmpfiles rule for a bound path races the container start.
        stateDirs = [
          {
            path = settings.stateDir;
            owner = settings.uid;
            group = settings.uid;
            mode = "0750";
          }
        ];

        # Required: an empty OIDC client secret breaks every login.
        secrets."oidc.env" =
          {
            OAUTH_CLIENT_SECRET = {
              file = oidcGen.files."openwebui-client-secret".path;
              required = true;
            };
          }
          // lib.optionalAttrs (settings.agentUrl != "") {
            # One key per URL, in order: llama-swap takes none, Hermes takes its own.
            OPENAI_API_KEYS = {
              file = config.clan.core.vars.generators.hermes-api.files."key".path;
              prefix = "sk-no-key-required;";
              required = true;
            };
          };

        ula = [
          {
            veth = aiVeth;
            hostAddress6 = aiHost;
            localAddress6 = aiCont;
          }
        ];

        bindMounts = {
          "/var/lib/open-webui" = {
            hostPath = settings.stateDir;
            isReadOnly = false;
          };
        };

        # Only the proxy reaches it.
        allowFrom = [
          {
            peer = settings.proxyAddress;
            port = settings.port;
          }
        ];

        config = {
          config,
          lib,
          ...
        }: {
          # Open WebUI is unfree (branding clause, waived under 50 users). The allowance is scoped to
          # this container's nixpkgs so the host's predicate stays narrow.
          nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) ["open-webui"];

          # The container builds its own pkgs: the posthog fix from modules/base.nix must be repeated here.
          nixpkgs.config.problems.handlers.posthog.broken = "warn";
          nixpkgs.overlays = [(import ../../lib/overlays.nix)];

          time.timeZone = "Europe/Berlin";
          users.users.open-webui = {
            isSystemUser = true;
            group = "open-webui";
            uid = settings.uid;
          };
          users.groups.open-webui.gid = settings.uid;

          # DynamicUser off: with a bind-mounted state directory it fails 238/STATE_DIRECTORY (EBUSY).
          systemd.services.open-webui.serviceConfig = {
            DynamicUser = lib.mkForce false;
            User = "open-webui";
            Group = "open-webui";
          };

          services.open-webui = {
            enable = true;
            host = "0.0.0.0";
            port = settings.port;
            stateDir = "/var/lib/open-webui";
            environmentFile = "${secretsDir}/oidc.env";

            environment =
              {
                # Makes the environment authoritative; otherwise the database wins after first launch.
                ENABLE_PERSISTENT_CONFIG = "False";

                ANONYMIZED_TELEMETRY = "False";
                DO_NOT_TRACK = "True";
                SCARF_NO_ANALYTICS = "True";

                WEBUI_URL = "https://${settings.hostName}";

                # llama-swap over the point-to-point veth.
                ENABLE_OPENAI_API = "True";
                ENABLE_OLLAMA_API = "False";
                OPENAI_API_BASE_URL = "${swapUrl}/v1";
                OPENAI_API_BASE_URLS = "${swapUrl}/v1" + lib.optionalString (settings.agentUrl != "") ";${settings.agentUrl}";
                # A placeholder: the OpenAI client refuses to send without an Authorization header.
                OPENAI_API_KEY = "sk-no-key-required";

                WEBUI_AUTH = "True";
              }
              // lib.optionalAttrs settings.oidc.enable {
                ENABLE_OAUTH_SIGNUP = "True";
                OAUTH_MERGE_ACCOUNTS_BY_EMAIL = "True";
                OAUTH_CLIENT_ID = settings.oidc.clientId;
                OPENID_PROVIDER_URL = "${settings.oidc.issuerUrl}/.well-known/openid-configuration";
                # The provider segment is the literal `oidc`. Authelia registers this and the legacy path.
                OPENID_REDIRECT_URI = "https://${settings.hostName}/oauth/oidc/login/callback";
                OAUTH_PROVIDER_NAME = "Authelia";
                OAUTH_SCOPES = "openid email profile groups";

                # PKCE must be requested explicitly: Authelia requires it and Open WebUI does not send it by
                # default. The symptom is a generic "email or password incorrect".
                OAUTH_CODE_CHALLENGE_METHOD = "S256";
                # Break-glass: reachable over an ssh forward when Authelia is down.
                ENABLE_LOGIN_FORM = "True";
              }
              // lib.optionalAttrs (settings.speechUrl != null) {
                AUDIO_STT_ENGINE = "openai";
                AUDIO_STT_OPENAI_API_BASE_URL = "${settings.speechUrl}/v1";
                AUDIO_STT_OPENAI_API_KEY = "sk-no-key-required";
                AUDIO_STT_MODEL = "whisper";
                # TTS is the browser's.
                AUDIO_TTS_ENGINE = "";
              }
              // lib.optionalAttrs (settings.searchUrl != null) {
                # Search results are injected, not offered as a tool: the tool path also registers `fetch_url`,
                # which gives Open WebUI arbitrary outbound HTTP.
                ENABLE_WEB_SEARCH = "True";
                WEB_SEARCH_ENGINE = "searxng";
                SEARXNG_QUERY_URL = settings.searchUrl;
                WEB_SEARCH_RESULT_COUNT = toString settings.searchResultCount;

                # Snippets only, no embedding: SearXNG is the only process here that talks to the internet.
                BYPASS_WEB_SEARCH_WEB_LOADER =
                  if settings.searchFetchesPages
                  then "False"
                  else "True";
                BYPASS_WEB_SEARCH_EMBEDDING_AND_RETRIEVAL =
                  if settings.searchEmbedsResults
                  then "False"
                  else "True";

                # Explicit: this decides whether a fetch may reach 10.0.90.0/24.
                ENABLE_LOCAL_WEB_FETCH = "False";
              }
              // lib.optionalAttrs (settings.imageUrl != null) {
                ENABLE_IMAGE_GENERATION = "True";
                IMAGE_GENERATION_ENGINE = "comfyui";
                COMFYUI_BASE_URL = settings.imageUrl;

                IMAGE_GENERATION_MODEL = settings.imageModel;
                IMAGE_SIZE = settings.imageSize;
                IMAGE_STEPS = toString settings.imageSteps;

                # Without this Open WebUI substitutes nothing and ComfyUI answers 400.
                COMFYUI_WORKFLOW_NODES =
                  builtins.toJSON settings.imageWorkflowNodes;
              }
              // lib.optionalAttrs
              (settings.imageUrl != null && settings.imageEditEnable) {
                # img2img uses the same ComfyUI path; ENABLE_IMAGE_EDIT is separate from generation.
                ENABLE_IMAGE_EDIT = "True";
                IMAGE_EDIT_ENGINE = "comfyui";
                IMAGE_EDIT_MODEL = settings.imageModel;
                IMAGES_EDIT_COMFYUI_BASE_URL = settings.imageUrl;

                # A JSON string, not an object: Open WebUI calls json.loads on it.
                IMAGES_EDIT_COMFYUI_WORKFLOW =
                  builtins.toJSON settings.imageEditWorkflow;
                IMAGES_EDIT_COMFYUI_WORKFLOW_NODES =
                  builtins.toJSON settings.imageEditWorkflowNodes;

                # IMAGE_EDIT_SIZE stays unset: the output size is the input's.
              };
          };
        };
      };
    };
  };
}
