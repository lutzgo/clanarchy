# roles.ollama: miralda only (780M iGPU, shared RAM).
# An over-long prompt is truncated silently here; pin contextLength.
{lib, ...}: {
  description = "Ollama with ROCm acceleration. Legacy path — miralda only; ernst uses roles.inference.";

  interface.options.models = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = ["qwen2.5-coder:7b"];
    description = ''
      Models to pre-pull at start. A tag that does not exist leaves ollama-model-loader in a
      restart loop. Check:
        curl -s -o /dev/null -w '%{http_code}\n' https://registry.ollama.ai/v2/library/<name>/manifests/<tag>
    '';
  };

  interface.options.contextLength = lib.mkOption {
    type = lib.types.nullOr lib.types.ints.positive;
    default = null;
    example = 4096;
    description = ''
      Value for `OLLAMA_CONTEXT_LENGTH`, or null. Pin it: unset, the window follows the model
      tag. An over-long prompt is not an error on Ollama: the head (system message, tools) is
      dropped and HTTP 200 returned.
    '';
  };

  interface.options.kvCacheType = lib.mkOption {
    type = lib.types.nullOr (lib.types.enum ["f16" "q8_0" "q4_0"]);
    default = null;
    example = "q8_0";
    description = ''
      Value for `OLLAMA_KV_CACHE_TYPE`, or null for f16. Non-null also sets
      `OLLAMA_FLASH_ATTENTION=1`. q8_0 lowers tool-call reliability without the opencode
      role's tool-call rule.
    '';
  };

  interface.options.hsaOverrideGfxVersion = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "11.0.3";
    description = ''
      Value for `HSA_OVERRIDE_GFX_VERSION`, or null. Only for APUs whose gfx target stock
      ROCm lacks (miralda: "11.0.3"); never on a natively supported card.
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
