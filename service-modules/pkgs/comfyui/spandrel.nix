# spandrel: architecture detection for upscale models (ComfyUI's upscale nodes).
# Not in nixpkgs. The PyPI sdist, not the monorepo: the repository also holds
# `spandrel_extra_arches` (non-commercial licence), which is deliberately not packaged.
{
  lib,
  buildPythonPackage,
  fetchPypi,
  setuptools,
  torch,
  torchvision,
  safetensors,
  numpy,
  einops,
  typing-extensions,
}:
buildPythonPackage rec {
  pname = "spandrel";
  version = "0.4.2";
  pyproject = true;

  src = fetchPypi {
    inherit pname version;
    hash = "sha256-/vpOqWbGpbdyHc8k8+IGKlqWo5XIvty1cPtVlx/cvMs=";
  };

  build-system = [setuptools];

  dependencies = [
    torch
    torchvision
    safetensors
    numpy
    einops
    typing-extensions
  ];

  # The tests download model weights; pythonImportsCheck is the guard.
  doCheck = false;

  pythonImportsCheck = ["spandrel"];

  meta = {
    description = "Auto-detection and loading of PyTorch image model architectures";
    homepage = "https://github.com/chaiNNer-org/spandrel";
    license = lib.licenses.mit;
  };
}
