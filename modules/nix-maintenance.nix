# Nix store maintenance for every machine: nh clean instead of nix.gc.
#
# nh clean keeps the newest `keep` generations of every profile no matter how
# old (nix.gc --delete-older-than could leave a long-idle machine with only its
# current one), and also drops stale `result*` and direnv GC roots. It never
# touches roots with other names, so ernst's /srv/state/fleet-prebuild/roots/
# <ref>-<machine> stay.
#
# nh is a CLI too: `nh search`, `nh os build` + diff. Never `nh os switch`: it
# bypasses clan vars (AGENTS.md §2).
{
  config,
  lib,
  ...
}: let
  cfg = config.clanarchy.nix;
in {
  options.clanarchy.nix = {
    keepSince = lib.mkOption {
      type = lib.types.str;
      default = "14d";
      description = "Generations and result/direnv GC roots younger than this are kept.";
    };
    keep = lib.mkOption {
      type = lib.types.ints.positive;
      default = 5;
      description = "Generations of each profile kept regardless of age.";
    };
  };

  config = {
    programs.nh = {
      enable = true;
      clean = {
        enable = true;
        dates = "weekly";
        extraArgs = "--keep-since ${cfg.keepSince} --keep ${toString cfg.keep}";
      };
    };
    nix.settings.auto-optimise-store = true;
  };
}
