# machines/ernst/containers/immich-month-albums/default.nix
#
# One album per capture month, named "YYYY/MM", in lgo's AND sgo's library,
# kept current by an hourly timer inside the immich container (127.0.0.1, no
# proxy).  The import's folder albums ("Bilder / 2024 / 05", …) are retired by
# the one-off `immich-month-albums-cleanup`; see the script's docstring.
#
# KEYS: one per account, each minted in THAT account (albums belong to the
# key's owner) with user.read, asset.read, album.read, album.create,
# albumAsset.create —
# plus album.delete for the one-off cleanup.
{
  config,
  lib,
  pkgs,
  ...
}: let
  accounts = ["lgo" "sgo"];

  tool = pkgs.writers.writePython3Bin "immich-month-albums" {
    libraries = [pkgs.python3Packages.requests];
    flakeIgnore = ["E501"];
  } (builtins.readFile ./immich_month_albums.py);

  gen = config.clan.core.vars.generators.immich-month-albums;
  envFile = "/run/immich-secrets/month-albums.env";
  keyEnv = a: "IMMICH_KEY_${lib.toUpper a}";

  # Root-only, by hand: reads the staged keys and runs the cleanup for one
  # account.  Dry run unless --apply is given.
  cleanup = pkgs.writeShellScriptBin "immich-month-albums-cleanup" ''
    set -eu
    case "''${1:-}" in ${lib.concatStringsSep "|" accounts}) ;; *)
      echo "usage: immich-month-albums-cleanup <${lib.concatStringsSep "|" accounts}> [--apply]" >&2; exit 2 ;; esac
    set -a; . ${envFile}; set +a
    acct=$1; shift
    exec ${lib.getExe tool} --key-env "IMMICH_KEY_''${acct^^}" cleanup "$@"
  '';
in {
  clan.core.vars.generators.immich-month-albums = {
    files = lib.genAttrs accounts (_: {secret = true;});
    prompts = lib.genAttrs accounts (a: {
      description = "Immich API key minted in ${a}'s account for monthly albums (user.read, asset.read, album.read, album.create, albumAsset.create, album.delete) — must NOT be blank";
      type = "hidden";
    });
    runtimeInputs = [pkgs.coreutils];
    # Bare keys: the staging unit writes the `NAME=` itself.
    script =
      lib.concatMapStrings (a: ''
        tr -d '\n' < "$prompts/${a}" > "$out/${a}"
      '')
      accounts;
  };

  clanarchy.containers.immich = {
    secrets."month-albums.env" = lib.listToAttrs (map (a:
        lib.nameValuePair (keyEnv a) {file = gen.files.${a}.path;})
      accounts);

    config = {...}: {
      environment.systemPackages = [tool cleanup];

      systemd.services.immich-month-albums = {
        description = "Add new Immich assets to their YYYY/MM albums";
        after = ["immich-server.service"];
        requires = ["immich-server.service"];
        serviceConfig = {
          Type = "oneshot";
          User = "immich"; # static: DynamicUser breaks on impermanence
          Group = "immich";
          StateDirectory = "immich-month-albums";
          EnvironmentFile = envFile;
        };
        # One account failing must not skip the other; the unit still fails.
        script =
          ''
            rc=0
          ''
          + lib.concatMapStrings (a: ''
            ${lib.getExe tool} --key-env ${keyEnv a} sync \
              --state-file /var/lib/immich-month-albums/${a}.json || rc=1
          '')
          accounts
          + ''
            exit $rc
          '';
      };

      systemd.timers.immich-month-albums = {
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = "hourly";
          RandomizedDelaySec = "5m";
          Persistent = true;
        };
      };
    };
  };
}
