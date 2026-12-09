# comfyui-workflow-templates-core: manifest helpers the templates meta-package re-exports
# at module scope. Required: without it the parent fails to import and ComfyUI does not start.
{
  lib,
  buildPythonPackage,
  fetchurl,
}:
buildPythonPackage rec {
  pname = "comfyui-workflow-templates-core";
  version = "0.3.337";
  format = "wheel";

  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/7a/24/489449c3a289411c7fa02af6479675e6621af66ee6dc824107d9eb3e103b/comfyui_workflow_templates_core-0.3.337-py3-none-any.whl";
    hash = "sha256-wBWIjhGjgMwCpxidShk9vzxL8I40khpHRkSysfzO9V8=";
  };

  doCheck = false;

  pythonImportsCheck = ["comfyui_workflow_templates_core"];

  meta = {
    description = "Manifest helpers for ComfyUI's workflow templates";
    homepage = "https://github.com/Comfy-Org/workflow_templates";
    license = lib.licenses.mit;
  };
}
