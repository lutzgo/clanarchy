# comfyui-workflow-templates-json: the template graphs as JSON (3.4 MB). Not in nixpkgs.
# The 470 MB of media bundles are skipped; see comfyui-workflow-templates.nix.
{
  lib,
  buildPythonPackage,
  fetchurl,
}:
buildPythonPackage rec {
  pname = "comfyui-workflow-templates-json";
  version = "0.1.72";
  format = "wheel";

  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/dc/b5/6f6b4a83f9e5ebdfa0b9c1ef77d0064396678724867837afbf9d7a310d61/comfyui_workflow_templates_json-0.1.72-py3-none-any.whl";
    hash = "sha256-HT/q61C//0Fk2bGauyITHMzOiAVaqT/UzOoZkYKZ884=";
  };

  doCheck = false;

  pythonImportsCheck = ["comfyui_workflow_templates_json"];

  meta = {
    description = "Workflow template JSON definitions for ComfyUI";
    homepage = "https://github.com/Comfy-Org/workflow_templates";
    license = lib.licenses.mit;
  };
}
