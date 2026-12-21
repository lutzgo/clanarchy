# machines/ernst/containers/pkgs/lutz-site.nix
#
# lutz.goclan.org: lgo's portfolio and application page, German at / and English
# at /en/.  An Astro site with no client-side JavaScript, built from ./lutz-site
# and served by an nginx on the Traefik container's loopback
# (containers/traefik.nix), the way Immich Book is.  $out is the built site.
#
# The words live in ./lutz-site/src/content.ts, both languages side by side.
# The CV in ./lutz-site/public/ is the PUBLIC variant (no birth date, address or
# phone), compiled from ~/goclan/Beruf/LinkedIn/cv/cv_hits_de.typ with
# `--input public=true`.
#
# After changing package.json or package-lock.json, refresh the hash:
#   prefetch-npm-deps machines/ernst/containers/pkgs/lutz-site/package-lock.json
{
  lib,
  buildNpmPackage,
  nodejs,
}:
buildNpmPackage {
  pname = "lutz-site";
  version = "1.0.0";

  src = lib.fileset.toSource {
    root = ./lutz-site;
    fileset = lib.fileset.unions [
      ./lutz-site/package.json
      ./lutz-site/package-lock.json
      ./lutz-site/astro.config.mjs
      ./lutz-site/src
      ./lutz-site/public
    ];
  };

  inherit nodejs;
  npmDepsHash = "sha256-9gXtDQ1OnSf5+rCFvj6xrGvjZMj8+nJY5Qp4jaiv1mU=";

  env.ASTRO_TELEMETRY_DISABLED = "1";

  installPhase = ''
    runHook preInstall
    cp -r dist $out
    runHook postInstall
  '';

  meta = {
    description = "Portfolio site for lutz.goclan.org";
    homepage = "https://lutz.goclan.org";
    platforms = lib.platforms.linux;
  };
}
