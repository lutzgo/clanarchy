# Ovumcy, a self-hosted cycle tracker (AGPL-3.0). The built web assets are committed upstream
# and embedded by go:embed, so this is a plain Go build. Tests are upstream's to run.
{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule rec {
  pname = "ovumcy";
  version = "2.4.1";
  src = fetchFromGitHub {
    owner = "ovumcy";
    repo = "ovumcy-web";
    rev = "v${version}";
    hash = "sha256-2+ghLNIJi4xAsEXKwc4KA30x1R+cXOMXZY0jBXjUbZM=";
  };
  vendorHash = "sha256-RJorNvLuxKGJmnj81Pcg3pOshT8In5Q7FckeTC6eLWE=";
  subPackages = ["cmd/ovumcy"];
  env.CGO_ENABLED = 0;
  ldflags = ["-s" "-w" "-X main.buildVersion=v${version}"];
  doCheck = false;
  meta = {
    description = "Self-hosted menstrual cycle tracker";
    homepage = "https://ovumcy.com";
    license = lib.licenses.agpl3Only;
    mainProgram = "ovumcy";
  };
}
