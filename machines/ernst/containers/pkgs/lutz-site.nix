# machines/ernst/containers/pkgs/lutz-site.nix
#
# lutz.goclan.org: lgo's portfolio and application page, German at / and English
# at /en/.  An Astro site with no client-side JavaScript, built from ./lutz-site
# and served by an nginx on the Traefik container's loopback
# (containers/traefik.nix), the way Immich Book is.  $out is the built site.
#
# The words live in ./lutz-site/src/content.ts, both languages side by side.
# The CVs in ./lutz-site/public/ are the PUBLIC variants (no birth date, address
# or phone), compiled with `--input public=true` from ~/goclan/Beruf/LinkedIn/cv/:
# lebenslauf-lutz-go.pdf from cv_it_de.typ, cv-lutz-go-en.pdf from cv_it_en.typ.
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
  npmDepsHash = "sha256-akG2ur3MztBpjvvkBWAq6Beko3+qIY4WzA91iMntk/4=";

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
