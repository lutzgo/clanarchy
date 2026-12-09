# comfyui-workflow-templates: the example workflows in ComfyUI's template browser.
# Not in nixpkgs. Checked by ComfyUI's startup version check: bump together with
# default.nix's ComfyUI version.
{
  lib,
  buildPythonPackage,
  fetchurl,
  comfyui-workflow-templates-core,
  comfyui-workflow-templates-json,
}:
buildPythonPackage rec {
  pname = "comfyui-workflow-templates";
  version = "0.11.57";
  format = "wheel";

  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/1e/df/12106a07f991d05f23d9d87000c9515f3b94b2a106d0f5c013d6d501c92c/comfyui_workflow_templates-0.11.57-py3-none-any.whl";
    hash = "sha256-Uem7MHKU2jiB8SapGxITMOD4ziDur8sqf2NPFGciBrU=";
  };

  # A meta-package over seven distributions. `core` and `json` are taken; the five media
  # bundles (470 MB of thumbnails) are not, which costs broken thumbnails only.
  # `dontCheckRuntimeDeps` covers exactly those five; pythonImportsCheck guards the rest.
  dontCheckRuntimeDeps = true;

  dependencies = [
    comfyui-workflow-templates-core
    comfyui-workflow-templates-json
  ];

  doCheck = false;

  pythonImportsCheck = ["comfyui_workflow_templates"];

  meta = {
    description = "Example workflow templates bundled with ComfyUI";
    homepage = "https://github.com/Comfy-Org/workflow_templates";
    # MIT, checked in the wheel's METADATA.
    license = lib.licenses.mit;
  };
}
