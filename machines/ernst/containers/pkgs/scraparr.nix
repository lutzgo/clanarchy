# machines/ernst/containers/pkgs/scraparr.nix
#
# Scraparr — M13.  A Prometheus exporter for the *arr suite.  Not in nixpkgs
# (surveyed against ernst's own pin on the session date, 2026-08-26: no
# `scraparr` attribute — the closest match is the unrelated `scraper` — and no
# module).
#
# ── THE EASIEST DERIVATION IN THIS DIRECTORY, AND WORTH SAYING WHY ───────────
#
#   umlautadaptarr.nix and cleanuparr.nix unpack prebuilt .NET publishes and
#   fight autoPatchelf; janitorr.nix builds a Spring Boot application from
#   source with a Gradle dependency lock.  This one is a plain setuptools
#   Python package whose six runtime dependencies — prometheus_client, requests,
#   werkzeug, python-dateutil, pyyaml, python-dotenv — are ALL already in
#   nixpkgs.  There is nothing to vendor, nothing to patch and nothing to pin
#   beyond the source tag.
#
#   That asymmetry is the reason M13 could absorb Scraparr and Jellyseerr even
#   if Janitorr's build had failed: they share a milestone, not a risk.
#
# ── UPSTREAM'S `version` IS NOT THE RELEASE VERSION ──────────────────────────
#
#   pyproject.toml says `version = "1.0.0"` and has said so since the project
#   was renamed; the actual release is the git tag (v3.1.0).  `version` below
#   follows the TAG, because that is the number a human compares against
#   upstream's releases page, and pyproject's is not maintained.
#
#   Nothing reads the pyproject version at run time, so overriding it is
#   cosmetic — but a derivation that reports 1.0.0 while tracking 3.1.0 is a
#   trap for whoever next asks "are we current?".
#
# ── IT NEEDS NO CONFIG FILE, AND THAT IS A DELIBERATE DEPLOYMENT CHOICE ──────
#
#   Scraparr looks for /app/src/scraparr/config/config.yaml (and a deprecated
#   second path), loads it through `load_yaml_config_safe`, and MERGES
#   environment variables over the top.  `_safe` means a missing file yields
#   `{}` rather than an error — verified by reading scraparr.py at v3.1.0, not
#   assumed from the name.
#
#   So the unit in containers/arr/ ships NO YAML at all and configures the
#   exporter entirely from an EnvironmentFile.  The reason is the API keys: see
#   the scraparr block in that file.
{
  lib,
  python3Packages,
  fetchFromGitHub,
}:
python3Packages.buildPythonApplication rec {
  pname = "scraparr";
  version = "3.1.0";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "thecfu";
    repo = "scraparr";
    tag = "v${version}";
    hash = "sha256-3VtZJNwjUfOw/nlA4J5NG/RdakYp0Hk84rmY286isWg=";
  };

  # Prowlarr's stats for the LAST HOUR, not for all time.
  #
  # Upstream calls /api/v1/indexerstats with no dates. Prowlarr then takes
  # startDate = DateTime.MinValue and loads its whole History table into
  # memory (HistoryRepository.Between → List<History>). On 2026-12-16 that was
  # 1.6 M rows, and one call ran for more than 3 minutes. Scraparr gives up
  # after 20 s, logs it at DEBUG only, and asks again 30 s later. So several
  # full loads ran at once, all the time. That was Prowlarr's "leak": 4 GB,
  # 9 GB of swap and an OOM kill every few hours. The same call for the last
  # hour answers in 0.2 s.
  #
  # The gauges now hold the last hour's counts, so the dashboard reads them
  # as they are, without increase(); see monitoring-dashboards.nix.
  postPatch = ''
    substituteInPlace src/scraparr/connectors/prowlarr.py \
      --replace-fail 'res = self.get("/indexerstats")' \
        'res = self.get("/indexerstats?startDate=" + time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 3600)))'

    # pyproject's stale 1.0.0 (see above). nixpkgs' pythonMetadataCheckPhase
    # fails the build when it differs from `version` (since 2026-12).
    substituteInPlace pyproject.toml \
      --replace-fail 'version = "1.0.0"' 'version = "${version}"'
  '';

  build-system = [python3Packages.setuptools];

  dependencies = with python3Packages; [
    prometheus-client
    requests
    werkzeug
    python-dateutil
    pyyaml
    python-dotenv
  ];

  # The test suite is not shipped in a way that runs without the repo's uv
  # environment, and this is an exporter whose correctness is observable from
  # its own /metrics output — which the PR test plan checks directly.
  doCheck = false;

  pythonImportsCheck = ["scraparr"];

  meta = {
    description = "Prometheus exporter for the *arr suite";
    homepage = "https://github.com/thecfu/scraparr";
    license = lib.licenses.gpl3Only;
    mainProgram = "scraparr";
  };
}
