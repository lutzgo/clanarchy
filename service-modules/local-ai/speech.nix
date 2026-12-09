# roles.speech: whisper.cpp STT.
{lib, ...}: {
  description = "Whisper speech-to-text on an OpenAI-shaped endpoint, arbitrated by llama-swap.";

  interface.options = {
    model = lib.mkOption {
      type = lib.types.str;
      default = "ggml-large-v3-turbo-q5_0.bin";
      description = ''
        Filename of the whisper ggml model; must match an entry in `roles.models`.
      '';
    };
    language = lib.mkOption {
      type = lib.types.str;
      default = "auto";
      description = ''
        `-l`. "auto" detects per utterance, for German prose with English terms in it.
      '';
    };
    threads = lib.mkOption {
      type = lib.types.ints.positive;
      default = 8;
      description = ''
        `-t`, CPU threads for whisper-server.
      '';
    };
    gpuTarget = lib.mkOption {
      type = lib.types.str;
      default = "gfx1100";
      description = ''
        ROCm GPU target for the whisper-cpp build. The build links HIP but ships no loadable
        `libggml-hip.so`, so whisper runs on CPU (about 2x realtime). If that changes, add
        whisper to the exclusive GPU group in the inference role.
      '';
    };
  };

  perInstance = {...}: {
    # Empty on purpose: llama-swap spawns whisper-server; inference.nix reads these settings.
    nixosModule = {...}: {};
  };
}
