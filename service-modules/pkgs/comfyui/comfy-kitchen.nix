# comfy-kitchen: Comfy-Org's kernel library, required by ComfyUI. Not in nixpkgs.
# The pure `py3-none-any` wheel is taken (no sdist exists; platform wheels are binary
# blobs). On this card only the `eager` (plain PyTorch) backend is available; the speed
# cost is not measured.
{
  lib,
  buildPythonPackage,
  fetchurl,
  torch,
}:
buildPythonPackage rec {
  pname = "comfy-kitchen";
  version = "0.2.33";
  format = "wheel";

  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/ed/af/7effaeade6a7edfd73440971b71b014cb940e967b564ce488852a22176d8/comfy_kitchen-0.2.33-py3-none-any.whl";
    hash = "sha256-16/g53LX+1O825WOLN40fR2TVmGTeAxsM37FFAPSugQ=";
  };

  # torch is imported but not declared by the wheel; named so there is exactly one torch.
  dependencies = [torch];

  # torch propagates ninja's setup hook, which replaces buildPhase and fails: a wheel has
  # nothing to build.
  dontUseNinjaBuild = true;
  dontUseNinjaInstall = true;
  dontUseNinjaCheck = true;

  doCheck = false;

  pythonImportsCheck = ["comfy_kitchen"];

  meta = {
    description = "Kernel library for ComfyUI (pure-Python backends; CUDA kernels not built)";
    homepage = "https://github.com/Comfy-Org/comfy-kitchen";
    license = lib.licenses.asl20;
  };
}
