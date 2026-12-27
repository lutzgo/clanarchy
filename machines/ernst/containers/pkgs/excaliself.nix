# Excaliself, self-hosted Excalidraw with accounts, live collaboration and an MCP server (MIT).
# Built the way upstream's Dockerfile builds it: `vite build` emits a self-contained Nitro server
# in .output, plus the three runtime node_modules the Dockerfile copies beside it.
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchPnpmDeps,
  pnpmConfigHook,
  pnpm_11,
  nodejs_22,
  makeWrapper,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "excaliself";
  version = "0.24.0";

  src = fetchFromGitHub {
    owner = "maciekzygmunt";
    repo = "excaliself";
    rev = "v${finalAttrs.version}";
    hash = "sha256-TB6I2eFL/ZLfYWzDKqtEbU6QEpGQyG0I85XBfyfAg68=";
  };

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_11;
    fetcherVersion = 5;
    hash = "sha256-JvpM26+iQxpT77poYyuVNKgE2GE9TKb83++AOOkxEuQ=";
  };

  nativeBuildInputs = [nodejs_22 pnpm_11 pnpmConfigHook makeWrapper];

  buildPhase = ''
    runHook preBuild
    # Node's default heap scales with RAM; upstream's Vite build needs ~4 GB.
    NODE_OPTIONS=--max-old-space-size=4096 pnpm build
    runHook postBuild
  '';

  # Migrations are read from ./drizzle relative to the working directory, and MCP's PNG export
  # loads resvg and wawoff2 from ./node_modules: the wrapper runs from $out/share/excaliself.
  installPhase = ''
    runHook preInstall
    app=$out/share/excaliself
    mkdir -p $app/node_modules/@resvg
    cp -r .output drizzle $app/
    cp -rL node_modules/@resvg/resvg-wasm $app/node_modules/@resvg/
    cp -rL node_modules/wawoff2 $app/node_modules/
    makeWrapper ${lib.getExe nodejs_22} $out/bin/excaliself \
      --chdir $app \
      --set-default NODE_ENV production \
      --add-flags $app/.output/server/index.mjs
    runHook postInstall
  '';

  meta = {
    description = "Self-hosted Excalidraw with accounts, live collaboration and MCP";
    homepage = "https://excaliself.com";
    license = lib.licenses.mit;
    mainProgram = "excaliself";
  };
})
