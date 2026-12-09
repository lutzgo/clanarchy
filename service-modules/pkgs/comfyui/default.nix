# ComfyUI, built from source against nixpkgs' ROCm PyTorch and spawned by llama-swap
# (a container could not be evicted by it; no usable image exists for gfx1100).
#
# The Python SET is overridden, mirroring nixpkgs' torchWithRocm including
# `prev.triton-no-cuda` (`final` recurses). That reproduces the cached torch, torchvision
# and torchaudio paths; a per-package override misses the cache and can leave two torches.
# No rocmGpuTargets override either: it would leave the cache (hours of compiling), and the
# stock list contains gfx1100. No HSA_OVERRIDE_GFX_VERSION.
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  makeWrapper,
  python3,
}: let
  # The one ROCm-enabled Python set everything below is built from.
  pythonRocm = python3.override {
    packageOverrides = final: prev: {
      torch = prev.torch.override {
        triton = prev.triton-no-cuda;
        rocmSupport = true;
        cudaSupport = false;
      };
    };
  };

  py = pythonRocm.pkgs;

  # Dependencies nixpkgs does not carry; read comfy-aimdo.nix first.
  comfyui-frontend-package = py.callPackage ./comfyui-frontend-package.nix {};
  comfyui-workflow-templates-core = py.callPackage ./comfyui-workflow-templates-core.nix {};
  comfyui-workflow-templates-json = py.callPackage ./comfyui-workflow-templates-json.nix {};
  comfyui-workflow-templates = py.callPackage ./comfyui-workflow-templates.nix {
    inherit comfyui-workflow-templates-core comfyui-workflow-templates-json;
  };
  comfyui-embedded-docs = py.callPackage ./comfyui-embedded-docs.nix {};
  comfy-aimdo = py.callPackage ./comfy-aimdo.nix {};
  comfy-kitchen = py.callPackage ./comfy-kitchen.nix {};
  spandrel = py.callPackage ./spandrel.nix {};

  # Ordered like ComfyUI's requirements.txt so a version bump can be diffed by eye.
  pythonEnv = pythonRocm.withPackages (ps: [
    comfyui-frontend-package
    comfyui-workflow-templates
    comfyui-embedded-docs

    ps.torch
    ps.torchsde
    ps.torchvision
    ps.torchaudio
    ps.numpy
    ps.einops
    ps.transformers
    ps.tokenizers
    ps.sentencepiece
    ps.safetensors
    ps.aiohttp
    ps.yarl
    ps.pyyaml
    ps.pillow
    ps.scipy
    ps.tqdm
    ps.psutil
    ps.alembic
    ps.sqlalchemy
    ps.filelock
    ps.av
    comfy-kitchen
    comfy-aimdo
    ps.requests
    ps.simpleeval
    ps.blake3

    # requirements.txt's "#non essential dependencies" block.
    ps.kornia
    spandrel
    ps.pydantic
    ps.pydantic-settings
    ps.pyopengl
  ]);
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "comfyui";
    version = "0.35.0";

    # The canonical owner; comfyanonymous/ComfyUI redirects here.
    src = fetchFromGitHub {
      owner = "Comfy-Org";
      repo = "ComfyUI";
      tag = "v${finalAttrs.version}";
      hash = "sha256-ffT9euBDsxpmq4wzd9R2QUcCgI/YnfQOsvC5HuAekUM=";
    };

    nativeBuildInputs = [makeWrapper];

    dontConfigure = true;
    dontBuild = true;

    # A source tree plus a wrapper: ComfyUI is run as `python main.py`, not installed.
    installPhase = ''
      runHook preInstall

      mkdir -p $out/share/comfyui
      cp -r . $out/share/comfyui/

      makeWrapper ${pythonEnv}/bin/python $out/bin/comfyui \
        --add-flags $out/share/comfyui/main.py

      runHook postInstall
    '';

    # The store copy is read-only: the caller must pass `--base-directory` (the inference
    # role does). No default on purpose.
    passthru = {
      inherit pythonEnv;
      python = pythonRocm;
      inherit
        comfyui-frontend-package
        comfyui-workflow-templates
        comfyui-workflow-templates-core
        comfyui-workflow-templates-json
        comfyui-embedded-docs
        comfy-aimdo
        comfy-kitchen
        spandrel
        ;
    };

    meta = {
      description = "Node-graph interface for diffusion models, built against ROCm PyTorch";
      homepage = "https://github.com/Comfy-Org/ComfyUI";
      license = lib.licenses.gpl3Only;
      mainProgram = "comfyui";
      platforms = lib.platforms.linux;
    };
  })
# Not in the environment: comfy-angle (binary wheel, one GLSL node pack),
# spandrel_extra_arches (non-commercial licence), ComfyUI-Manager (runtime pip installs;
# a wanted node becomes a derivation).

