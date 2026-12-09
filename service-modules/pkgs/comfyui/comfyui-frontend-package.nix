# comfyui-frontend-package: ComfyUI's web UI as upstream's prebuilt wheel. Not in nixpkgs.
# The version is pinned by ComfyUI's requirements.txt and checked at startup: bump only
# together with default.nix. A Python package because ComfyUI finds it by importing it.
{
  lib,
  buildPythonPackage,
  fetchurl,
}:
buildPythonPackage rec {
  pname = "comfyui-frontend-package";
  version = "1.51.10";
  format = "wheel";

  # fetchurl on the wheel URL; fetchPypi would only reconstruct it.
  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/db/66/0f951eb4a77fff00c093e9796667192812d03dabd836653f6b6295a11a7e/comfyui_frontend_package-1.51.10-py3-none-any.whl";
    hash = "sha256-UufSmfCwYcG2Yhfve2TfuhdjVdnfclKM9Dgcqi2us/s=";
  };

  doCheck = false;

  pythonImportsCheck = ["comfyui_frontend_package"];

  meta = {
    description = "Prebuilt web frontend assets for ComfyUI";
    homepage = "https://github.com/Comfy-Org/ComfyUI_frontend";
    license = lib.licenses.gpl3Only;
  };
}
