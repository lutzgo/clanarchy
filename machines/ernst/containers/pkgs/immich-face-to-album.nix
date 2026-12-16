# machines/ernst/containers/pkgs/immich-face-to-album.nix
#
# Adds every asset showing a given set of people to an existing Immich album
# (an "auto-updating album").  Run by a timer in the immich container; see
# containers/immich.nix.
{
  lib,
  python3Packages,
  fetchFromGitHub,
}:
python3Packages.buildPythonApplication rec {
  pname = "immich-face-to-album";
  version = "1.0.17";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "romainrbr";
    repo = "immich-face-to-album";
    tag = version;
    hash = "sha256-D7jb8n8myMKfehM80rgTY0RKnB8dLOI8f9cgssNcYVc=";
  };

  # setuptools_scm reads the version from git, and the fetched tree has none.
  env.SETUPTOOLS_SCM_PRETEND_VERSION = version;

  build-system = with python3Packages; [setuptools setuptools-scm];

  dependencies = with python3Packages; [click requests];

  nativeCheckInputs = with python3Packages; [
    pytestCheckHook
    pytest-cov-stub
    pytest-mock
    requests-mock
  ];

  pythonImportsCheck = ["immich_face_to_album"];

  meta = {
    description = "Sync the photos of one or more Immich people into an album";
    homepage = "https://github.com/romainrbr/immich-face-to-album";
    license = lib.licenses.wtfpl;
    mainProgram = "immich-face-to-album";
  };
}
