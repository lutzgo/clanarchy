# roles.imagegen: ComfyUI, built from source (pkgs/comfyui) and spawned by llama-swap.
{lib, ...}: {
  description = "ComfyUI image generation, spawned by llama-swap, exclusive with the LLM on the GPU.";

  interface.options = {
    stateDir = lib.mkOption {
      type = lib.types.path;
      default = "/srv/state/comfyui";
      description = ''
        ComfyUI's `--base-directory`: outputs, inputs, temp, user settings, custom_nodes. On
        zdata, owned by the inference role's user. Not the model store: weights come from
        roles.models.
      '';
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      example = ["--lowvram"];
      description = ''
        Extra arguments appended to ComfyUI's command line, verbatim.

        NOT a tuning knob, and one entry in it is load-bearing.

        ── `--use-split-cross-attention` IS NOT OPTIONAL ON ROCm ─────────

        PyTorch's SDPA cross-attention is SILENTLY WRONG on torch 2.11 +
        ROCm 7.2.3 / gfx1100.  Self-attention is fine, so images come out
        sharp and coherent — and completely unrelated to the prompt, because
        cross-attention is where the text conditioning enters the UNet.
        Bisected on ernst 2026-09-10 against a CPU control that used the
        same derivation and produced the correct image; see the settings in
        clan.nix for the full arm-by-arm record.

        It is set per-machine rather than defaulted here because it is a
        property of a GPU stack, not of the role — but any ROCm consumer
        almost certainly needs it, and a machine that omits it will not
        fail, it will just generate the wrong pictures.

        ── EVERYTHING ELSE ──────────────────────────────────────────────

        The VRAM-pressure flags (`--lowvram`, `--novram`,
        `--disable-smart-memory`) exist for cards that must share, and this
        one does not have to: llama-swap's exclusive group evicts the coder
        model BEFORE ComfyUI is spawned, so ComfyUI gets the whole card.
        Reaching for `--lowvram` here is usually a sign that the exclusion is
        not working and should be diagnosed rather than papered over.

        DO NOT PUT `--listen`, `--port`, `--base-directory` OR
        `--extra-model-paths-config` HERE.  Those are set from this role's
        settings and llama-swap's `${"\${PORT}"}` macro; a second copy would
        win or lose depending on argparse order, which is not a thing to
        discover at runtime.
      '';
    };
  };

  perInstance = {...}: {
    # Empty on purpose: llama-swap spawns ComfyUI, so the exclusive GPU group can evict it.
    nixosModule = {...}: {};
  };
}
