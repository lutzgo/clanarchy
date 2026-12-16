# machines/ernst/containers/pkgs/immich-book.nix
#
# Immich Book: a static React app that lays out an Immich album as a printable
# PDF photo book, entirely in the browser.  Built for the /book/ prefix of
# photos.goclan.org (containers/traefik.nix serves it), so it is same-origin
# with Immich and needs no CORS.  $out is the built site, nothing else.
{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
}:
buildNpmPackage {
  pname = "immich-book";
  version = "0-unstable-2025-12-07";

  src = fetchFromGitHub {
    owner = "ch1bo";
    repo = "immich-book";
    rev = "bda8daea8b9dd1e035813f1f7a8fa169ff9153f2";
    hash = "sha256-kxQ25fqeidIDIx7j5XCXhIqwF6BVa9VJLP7iyvk8EsI=";
  };

  # Upstream PR #9 (open), the API half only: Immich 3 no longer returns an album's assets from
  # GET /albums/:id ("Cannot read properties of undefined (reading 'sort')") and renamed the
  # shared-albums query to `isShared`. Album contents are read through the search API instead,
  # with @immich/sdk 3. Drop the patch once upstream has it.
  patches = [./immich-book-album-assets.patch];

  npmDepsHash = "sha256-98hVsolQKQFKepcHtkNT1bXVUBYAYlQAF/JepH3K0uY=";

  # vite.config.js reads this into `base`; assets resolve under /book/.
  env.VITE_BASE_PATH = "/book/";

  installPhase = ''
    runHook preInstall
    cp -r dist $out
    runHook postInstall
  '';

  meta = {
    description = "Create photo books from Immich albums";
    homepage = "https://github.com/ch1bo/immich-book";
    license = lib.licenses.agpl3Only;
  };
}
