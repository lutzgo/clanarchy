# roles.webui: Open WebUI in an nspawn container on the services VLAN.
{lib, ...}: {
  description = "Open WebUI on VLAN 90 behind Traefik + Authelia, talking only to llama-swap.";

  interface.options = {
    mac = lib.mkOption {
      type = lib.types.str;
      example = "02:00:00:90:00:0f";
      description = ''
        Container eth0 MAC, allocated in
        machines/ernst/allocations.nix.  The UDM-Pro DHCP reservation keys on
        this; a reservation outside the 10.0.90.6–.254 pool is accepted by
        UniFi and then silently ignored, which M2b, M5 and M6 each lost a
        round to.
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
        Public hostname.  MUST have a Technitium record BEFORE this is
        deployed and before the name is typed anywhere — M17's NXDOMAIN
        lesson: a browser that gets NXDOMAIN once caches it, and the fix then
        looks like a broken deploy.

        Must also appear in `protectedHosts` in
        machines/ernst/containers/ingress-policy.nix, or Authelia's
        default_policy = "deny" returns 403 to a user who has just logged in
        successfully — the RomM failure that file exists to prevent.
      '';
    };
    proxyAddress = lib.mkOption {
      type = lib.types.str;
      default = "10.0.90.12";
      description = ''
        Traefik's address.  The container firewall permits this and only
        this, so a backend-bypass attempt from anywhere else on VLAN 90 —
        including the qBittorrent microvm one layer-2 hop away — times out
        rather than reaching the app.
      '';
    };
    inferenceAddress = lib.mkOption {
      type = lib.types.str;
      example = "fdca:fe91::1";
      description = ''
        Host end of THIS container's veth to ernst, where llama-swap is
        reachable.  Open WebUI talks to the inference stack and to nothing
        else on the host.

        Same shape as M6's mon0 and for the same reason: llama-swap is bound
        to the host's loopback and a container cannot reach that, so the link
        is an explicit point-to-point ULA rather than opening the port.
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
    searchUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "http://10.0.90.24:8888/search";
      description = ''
        SearXNG's `/search` endpoint — `SEARXNG_QUERY_URL`.  Null disables
        web search entirely.

        MUST INCLUDE THE `/search` PATH.  Open WebUI passes this string
        straight to `session.get()` with the query as parameters
        (retrieval/web/searxng.py); it appends nothing.  A base URL without
        the path gets SearXNG's landing page, which is HTML, and the JSON
        decode fails with an error that names neither.

        The `<query>` placeholder some upstream docs show is legacy — 0.11.0
        strips everything from `?` onward if it sees one — so do not write it.
      '';
    };

    searchResultCount = lib.mkOption {
      type = lib.types.ints.positive;
      default = 5;
      description = ''
        `WEB_SEARCH_RESULT_COUNT` — how many results are put in front of the
        model.  Upstream's default is 3.

        This is a CONTEXT BUDGET, and on this machine the budget is real and
        enforced: the coder model runs a 32768-token window and llama.cpp
        answers an over-long prompt with HTTP 400 rather than silently
        truncating it the way ollama did (see the header of this file).  Five
        snippets is a few hundred tokens and leaves the window to the
        conversation; it is raisable, but raise it knowing what it spends.
      '';
    };

    searchFetchesPages = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether OPEN WEBUI itself fetches the full text of each result page,
        rather than passing SearXNG's snippets to the model.

        FALSE, AND THIS IS THE EGRESS DECISION M20 OWES AN ANSWER TO.

        The roadmap frames the milestone as "SearXNG must reach the internet;
        nothing else in the M19 stack does".  That is only achievable at
        false.  Open WebUI's default is the opposite — `BYPASS_WEB_SEARCH_WEB_LOADER`
        defaults to False (config.py:1145), meaning the web loader runs — and
        at that default the container holding the household's conversation
        history, its OIDC client secret and the only veth to llama-swap also
        acquires arbitrary outbound HTTP to whatever hosts the results name.
        SearXNG, by contrast, holds nothing.  Two internet-facing services
        where the milestone intended one, and the wrong one gained it.

        THE HONEST COUNTERWEIGHT, because the case is not one-sided: Open
        WebUI 0.11.0 does defend that path.  `validate_url` rejects non-global
        addresses unless `ENABLE_LOCAL_WEB_FETCH` (default False), blocks the
        cloud metadata endpoints, rejects parser-confusing characters, and
        `_SSRFSafeResolver`/`_SSRFSafeAdapter` re-check the IP at connect time
        to close DNS rebinding and redirect-based pivots
        (retrieval/web/utils.py).  This is not the unguarded fetcher it might
        have been, and the argument below does not rest on pretending it is.

        It rests on two things that hold anyway:

          1. SCOPE.  Snippets-only means exactly one process in this stack
             makes outbound connections, and its reachable set is the
             declared engine list.  That is a boundary that can be stated in
             one sentence and checked with one command, which is worth more
             than a defended-but-unbounded one.
          2. CONTEXT.  Full page text for five results routinely exceeds the
             32768-token window.  M19 made that failure loud rather than
             silent (HTTP 400 naming both numbers), so the symptom would be
             searches that fail outright once the pages happen to be long —
             an intermittent, content-dependent break.

        WHAT IT COSTS, stated plainly rather than buried: the model sees
        title, URL and SearXNG's snippet per result — not the page.  For
        "rate your sources", which is the question that opened this
        milestone, that is enough to judge and cite a source and NOT enough
        to have read it.  If answers turn out to need the page text, this is
        the one option to flip, and flipping it is a deliberate widening of
        egress rather than a tuning change.
      '';
    };

    searchEmbedsResults = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether search results go through the embedding/vector-DB path
        instead of straight into the model's context.

        FALSE, and unlike `searchFetchesPages` this one is barely a trade.

        At Open WebUI's default (`BYPASS_WEB_SEARCH_EMBEDDING_AND_RETRIEVAL`
        = False) the results are embedded into a per-query vector collection
        first.  That needs an embedding model, and the default one is
        `sentence-transformers/all-MiniLM-L6-v2` with
        `RAG_EMBEDDING_MODEL_AUTO_UPDATE` defaulting to True
        (config.py:990-996) — i.e. an UNPINNED, UN-HASH-VERIFIED DOWNLOAD
        FROM HUGGINGFACE, fetched at runtime, into a container, on first use.

        This repo has a mechanism for exactly that problem and it is
        `roles.models`: every weight the GPU tier loads is a URL and a hash,
        verified at fetch and again at boot, because "a model reference that
        was merely plausible" has cost this project twice.  Turning this on
        would reintroduce the failure mode that role exists to make
        unrepresentable — and it would do it for a 90 MB model whose only job
        is to rank five snippets that are already ranked by relevance score.

        At false there is no embedding model, no vector collection, and no
        startup dependency on HuggingFace being reachable.
      '';
    };
    imageUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        ComfyUI base URL. Null disables image generation.

        For llama-swap this must carry the `/upstream/<model>` prefix —
        Open WebUI speaks ComfyUI's own API, which has no model name in it
        for llama-swap to dispatch on.
      '';
    };

    # Image settings live here, not in the UI: with ENABLE_PERSISTENT_CONFIG=False a UI value
    # is reverted at the next restart. An empty model name asks ComfyUI for a missing checkpoint.
    imageModel = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "sd_xl_base_1.0.safetensors";
      description = ''
        `IMAGE_GENERATION_MODEL` — the checkpoint filename ComfyUI loads,
        as it appears in ComfyUI's `checkpoints` category.

        Required when `imageUrl` is set, and ASSERTED against the model set:
        it must name a `roles.models` entry declared with
        `subdir = "checkpoints"` on this machine.  A name that is merely
        plausible is the failure mode this module has paid for twice —
        `qwen3-coder:8b` sat in a restart loop for months — and here it
        would present as an image request that fails inside ComfyUI, three
        layers from the typo.
      '';
    };

    imageSize = lib.mkOption {
      type = lib.types.str;
      default = "1024x1024";
      description = ''
        `IMAGE_SIZE`, substituted into the workflow's EmptyLatentImage.

        1024x1024, NOT Open WebUI's 512x512 default, and this is a property
        of the checkpoint rather than a preference: SDXL is trained at
        1024x1024 and is known to degrade at 512.  Left at the default it
        would have produced working-but-poor images — worse than a clean
        failure, because nothing would say anything was wrong.

        A non-SDXL checkpoint may well want a different value; it belongs
        next to whatever `imageModel` names.
      '';
    };

    imageWorkflowNodes = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      description = ''
        `COMFYUI_WORKFLOW_NODES` — which node of the ComfyUI workflow each
        generation parameter is written into.

        ── WITHOUT THIS, NOTHING IS SUBSTITUTED AND THE REQUEST IS A 400 ──

        Open WebUI does not inspect the workflow.  `_apply_workflow_nodes()`
        (utils/images/comfyui.py:147) iterates THIS LIST and writes each
        value into the node id it names; the list defaults to an EMPTY
        STRING, which `json.loads` turns into `[]` (config.py:1456), and an
        empty list means the loop body never runs.

        So the bundled workflow is POSTed with its placeholders intact —
        `ckpt_name: "model.safetensors"`, 512x512, and the literal prompt
        text `"Prompt"` — and ComfyUI rejects the unknown checkpoint:

          POST /upstream/comfyui/prompt -> 400 Bad Request

        Open WebUI surfaces that as "An error occurred while generating an
        image" and logs only `ClientResponseError: 400`, never the body,
        so the reason is invisible from its side.  Measured on ernst
        2026-09-10: replaying the SAME workflow with the substitutions
        applied by hand was accepted (`{"prompt_id": …, "node_errors": {}}`),
        which is what isolated it to this list rather than to the workflow,
        the checkpoint, the bridge or llama-swap — all four of which were
        working.

        The node ids below are those of Open WebUI's own bundled workflow
        (`COMFYUI_DEFAULT_WORKFLOW`, config.py):

          3  KSampler                5  EmptyLatentImage   7  CLIPTextEncode (neg)
          4  CheckpointLoaderSimple  6  CLIPTextEncode     8  VAEDecode / 9 SaveImage

        This role does NOT override `COMFYUI_WORKFLOW`, so these ids refer to
        the workflow Open WebUI ships.  **Anything that replaces that
        workflow has to replace this list in the same change** — the ids are
        positional references into one specific document, and a workflow
        whose ids differ silently writes parameters into the wrong nodes, or
        into nodes that do not exist.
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
        `IMAGE_STEPS`, substituted into the workflow's KSampler.

        20 matches the value in Open WebUI's own bundled workflow; the env
        default of 50 overrides that with 2.5x the sampling work. Which is
        actually better on this card and this checkpoint is a question for a
        measurement rather than for this description — 20 is the
        conservative starting point, not a claim.
      '';
    };

    # Image editing (img2img): a separate Open WebUI subsystem with its own model and workflow.
    imageEditEnable = lib.mkEnableOption ''
      image editing (img2img): upload a picture with a prompt and transform it

      Points at the SAME ComfyUI as generation, over the same bridge — no new
      listener and no new firewall rule.  Open WebUI uploads the source image
      to ComfyUI's `/api/upload/image` and passes back the filename it is
      given, which the workflow's LoadImage node consumes
    '';

    imageEditWorkflow = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
      description = ''
        The img2img workflow, as a ComfyUI prompt graph.

        UNLIKE GENERATION, OPEN WEBUI SHIPS NO DEFAULT HERE.
        `IMAGES_EDIT_COMFYUI_WORKFLOW` defaults to the empty string
        (config.py:1506), so an edit request against an unset workflow posts
        nothing usable.  The graph below therefore has to exist in this repo
        rather than being a couple of env vars over an upstream default.

        It is the generation graph with the latent source swapped: instead of
        an `EmptyLatentImage`, a `LoadImage` (10) feeds a `VAEEncode` (11)
        which feeds the sampler's `latent_image`.  That is the whole of
        img2img.

        `denoise` is the parameter that matters and it is baked in at 0.75:
        1.0 ignores the input entirely (it is then plain generation), and low
        values return the input barely touched.  0.75 transforms the subject
        while keeping composition, lighting and shadows — verified on ernst
        2026-09-10 by editing a photo of a red apple with "turn the cat
        bright orange, oil painting style" and getting the same object, same
        table, same shadow, different subject.

        NO `EmptyLatentImage` MEANS NO width/height, deliberately: the output
        size comes from the input image, which is what img2img should do.
        `IMAGE_EDIT_SIZE` is left unset for the same reason.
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
        `IMAGES_EDIT_COMFYUI_WORKFLOW_NODES` — the same substitution
        mechanism generation uses, and the same consequence if it is empty:
        nothing is substituted and the placeholders are posted verbatim.

        ── IT IS DELIBERATELY SHORTER THAN THE GENERATION MAP ────────────

        `steps` IS OMITTED ON PURPOSE, and this is not tidiness.  The edit
        caller builds its payload without one (routers/images.py: only
        `image`, `prompt` and optionally `width`/`height`/`n`), so
        `payload.steps` is None — and `_apply_workflow_nodes` writes whatever
        it finds:

          workflow[node_id]['inputs']['steps'] = payload.steps   # -> null

        A `steps` entry here would therefore put JSON `null` into the
        KSampler on every edit and ComfyUI would reject the graph.  `seed` is
        safe by contrast, because that branch substitutes a random value when
        the payload has none.

        `width`/`height` are omitted for a different reason: there is no
        `EmptyLatentImage` in an img2img graph, so there is nothing for them
        to set — the size comes from the uploaded image.

        `image` carries the filename ComfyUI returned from its own upload
        endpoint, and the payload is a LIST, so `node_ids` is indexed
        positionally against it (`payload.image[idx]`).  One LoadImage, one
        entry.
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
        secrets."oidc.env".OAUTH_CLIENT_SECRET = {
          file = oidcGen.files."openwebui-client-secret".path;
          required = true;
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
