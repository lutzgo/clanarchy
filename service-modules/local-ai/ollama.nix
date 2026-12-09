# roles.ollama: miralda only (780M iGPU, shared RAM).
# An over-long prompt is truncated silently here; pin contextLength.
{lib, ...}: {
  description = "Ollama with ROCm acceleration. Legacy path — miralda only; ernst uses roles.inference.";

  interface.options.models = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = ["qwen2.5-coder:7b"];
    description = ''
      Models to pre-pull when the service starts.

      Tags must exist in ollama's library — a wrong one is not a warning, it
      fails the pull and leaves ollama-model-loader.service in a restart loop.
      This defaulted to `qwen3-coder:8b` for a long time, which has never
      existed (qwen3-coder publishes only 30b and 480b), so the loader had
      been failing on every machine since it was introduced.

      Check before changing:
        curl -s -o /dev/null -w '%{http_code}\n' \
          https://registry.ollama.ai/v2/library/<name>/manifests/<tag>

      THIS IS THE FAILURE MODE roles.models REPLACES on ernst: there, a model
      is a URL and a hash that are verified at fetch time and again at every
      boot, so "a tag that never existed" is not a representable state.
    '';
  };

  interface.options.contextLength = lib.mkOption {
    type = lib.types.nullOr lib.types.ints.positive;
    default = null;
    example = 4096;
    description = ''
      Value for `OLLAMA_CONTEXT_LENGTH`, or null to leave it unset.

      PIN IT.  Left unset, ollama derives the context PER MODEL, so the tag in
      `models` above silently sets the context window for every client with no
      diff that shows it.  Measured: `qwen3-coder:30b` → 32768,
      `qwen2.5-coder:7b` → 4096.

      Exceeding the window is NOT an error on ollama.  The prompt is truncated
      to roughly num_ctx/2, the TAIL IS KEPT and the HEAD DISCARDED — which is
      where the system message and the tool definitions live — and HTTP 200 is
      returned with no flag anywhere.  Re-measured 2026-09-08 during M19: a
      16,694-token prompt became 4,098 tokens and the model answered a question
      about the discarded head by INVENTING a placeholder-shaped MAC address.

      llama.cpp refuses the same request with HTTP 400 naming both numbers,
      which is why ernst moved.  On this role the hazard is unchanged and
      pinning the window is the only defence.
    '';
  };

  interface.options.kvCacheType = lib.mkOption {
    type = lib.types.nullOr (lib.types.enum ["f16" "q8_0" "q4_0"]);
    default = null;
    example = "q8_0";
    description = ''
      Value for `OLLAMA_KV_CACHE_TYPE`, or null for ollama's default (f16).
      Setting anything other than null also sets `OLLAMA_FLASH_ATTENTION=1`,
      which is its prerequisite.

      On ollama, flash attention ALONE saves nothing (measured identical to
      baseline) — it is the enabler, not the saving.  Note this is NOT true of
      llama.cpp, where `-fa on` saves 1667 MiB at 32k; do not carry the
      ollama-era statement across.

      q8_0 roughly HALVES tool-call reliability at a baseline system prompt
      (40%/36% vs f16's 83%/83%) and costs nothing once the client sends the
      `<tool_call>` reinforcement the opencode role ships.  At a 4096 window
      it buys nothing worth having, so miralda leaves this null.
    '';
  };

  interface.options.hsaOverrideGfxVersion = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "11.0.3";
    description = ''
      Value for `HSA_OVERRIDE_GFX_VERSION`, or null to leave it unset.

      Only needed when the GPU's gfx target is absent from stock ROCm kernel
      libraries, which is the case for AMD APUs — miralda's Phoenix iGPU is
      gfx1103 and needs "11.0.3".  Discrete cards ROCm supports natively must
      leave this null: forcing an override there makes ROCm select the wrong
      kernels for a card that already has correct ones.
    '';
  };

  perInstance = {settings, ...}: {
    nixosModule = {
      config,
      pkgs,
      lib,
      ...
    }: {
      services.ollama = {
        enable = true;
        package = pkgs.ollama-rocm;
        loadModels = settings.models;
        environmentVariables =
          {
            ROCR_VISIBLE_DEVICES = "0";
          }
          // lib.optionalAttrs (settings.hsaOverrideGfxVersion != null) {
            HSA_OVERRIDE_GFX_VERSION = settings.hsaOverrideGfxVersion;
          }
          // lib.optionalAttrs (settings.contextLength != null) {
            OLLAMA_CONTEXT_LENGTH = toString settings.contextLength;
          }
          // lib.optionalAttrs (settings.kvCacheType != null) {
            OLLAMA_FLASH_ATTENTION = "1";
            OLLAMA_KV_CACHE_TYPE = settings.kvCacheType;
          };

        # Static user: DynamicUser + impermanence cannot write /persist/var/lib/private.
        user = "ollama";
        group = "ollama";
      };

      users.users.ollama = {
        isSystemUser = true;
        group = "ollama";
        home = "/var/lib/ollama";
        createHome = false;
        description = "Ollama inference daemon";
      };
      users.groups.ollama = {};

      systemd.services.ollama.serviceConfig.DynamicUser = lib.mkForce false;

      # Upstream's 1s retry buys nothing on a network or storage failure.
      systemd.services.ollama-model-loader.serviceConfig = {
        Restart = lib.mkForce "on-failure";
        RestartSec = lib.mkForce "30s";
      };

      systemd.tmpfiles.rules = [
        "L+ /opt/rocm/hip - - - - ${pkgs.rocmPackages.clr}"
        # Must exist, or the unit fails 226/NAMESPACE (it is in ReadWritePaths).
        "d /var/lib/ollama/models 0700 ollama ollama -"
      ];

      environment.persistence."/persist".directories = [
        {
          directory = "/var/lib/ollama";
          user = "ollama";
          group = "ollama";
          mode = "0700";
        }
      ];
    };
  };
}
