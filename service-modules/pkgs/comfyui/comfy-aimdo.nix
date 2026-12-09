# comfy-aimdo: Comfy-Org's VRAM offloader, imported by ComfyUI at module scope. Not in
# nixpkgs. The pure `py3-none-any` wheel is taken: PyPI has no sdist, and the platform
# wheels carry a prebuilt native library. Without that library ComfyUI runs with dynamic
# offloading disabled, which costs nothing while the LLM is evicted before ComfyUI starts.
# A checkpoint that does not fit in 24 GiB would need `aimdo_rocm.so` built from source.
{
  lib,
  buildPythonPackage,
  fetchurl,
}:
buildPythonPackage rec {
  pname = "comfy-aimdo";
  version = "0.5.3";
  format = "wheel";

  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/e4/ef/9a94b88981e51dea163f2fdf98cd28424276fab6a31dc7e22ce89018778f/comfy_aimdo-0.5.3-py3-none-any.whl";
    hash = "sha256-sJQBRDnUGocFEDEjyXtOoqT4WE+uIMsUuVNLa4Ky6Xw=";
  };

  doCheck = false;

  # The modules ComfyUI imports must import without the native library.
  pythonImportsCheck = [
    "comfy_aimdo.control"
    "comfy_aimdo.host_buffer"
    "comfy_aimdo.model_vbar"
  ];

  meta = {
    description = "PyTorch VRAM allocator with on-demand weight offloading, for ComfyUI (pure-Python bindings; native offloader not built)";
    homepage = "https://github.com/Comfy-Org/comfy-aimdo";
    license = lib.licenses.gpl3Only;
  };
}
