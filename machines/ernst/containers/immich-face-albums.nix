# machines/ernst/containers/immich-face-albums.nix
#
# Auto-updating albums: every asset that shows the listed people is added to
# an existing Immich album, hourly, by immich-face-to-album inside the immich
# container.  It talks to 127.0.0.1:2283, so no proxy, no firewall rule.
#
# TO ADD AN ALBUM: create it in Immich, then copy the last path segment of the
# album's URL and of each person's URL (People) into `faceAlbums` below.  The
# list starts empty, and nothing (unit, secret, clan-var prompt) exists until
# it has an entry, so an empty list never blocks a deploy on a prompt.
#
# THE KEY is lgo's own, minted under Account Settings -> API Keys with
# person.read, asset.read, album.read and albumAsset.create (add
# albumAsset.delete only if an entry uses --remove-non-matching).  Run
# `clan vars generate ernst` from a terminal BEFORE the deploy that adds the
# first entry.  Albums belong to the key's owner.
{
  config,
  lib,
  pkgs,
  ...
}: let
  # { name; album; faces = [ … ]; extraArgs = [ ]; } — faces are OR-ed;
  # extraArgs takes the CLI's flags, e.g. "--require-all-faces".
  faceAlbums = [
    {
      name = "gofamily"; # album "GoFamily", owned by lgo
      album = "8f68a948-4343-4e09-8938-ec960ab3a6f9";
      faces = [
        "2c584684-10e4-4994-a5a5-56391a6f4853" # Lutz
        "4e895e15-aa5a-4bb0-9367-be8a826ba7af" # Sarinah
        "73c1becd-b284-4a47-b39f-fd12aa87f4f0" # Max
      ];
    }
    {
      name = "max"; # album "Max", owned by lgo
      album = "cacb9c16-7dc5-4df6-b9cd-c8ad9d75fae9";
      faces = ["73c1becd-b284-4a47-b39f-fd12aa87f4f0"];
    }
  ];

  pkg = pkgs.callPackage ./pkgs/immich-face-to-album.nix {};
  gen = config.clan.core.vars.generators.immich-face-albums;
  envFile = "/run/immich-secrets/face-albums.env";

  runOne = a:
    lib.escapeShellArgs (
      [
        (lib.getExe pkg)
        "--server"
        "http://127.0.0.1:2283"
        "--album"
        a.album
        "--state-file"
        "/var/lib/immich-face-albums/${a.name}.json"
      ]
      ++ lib.concatMap (f: ["--face" f]) a.faces
      ++ (a.extraArgs or [])
    )
    # The CLI takes the key only as --key; it stays inside the container.
    + " --key \"$IMMICH_API_KEY\"";
in
  lib.mkIf (faceAlbums != []) {
    clan.core.vars.generators.immich-face-albums = {
      files."api-key".secret = true;
      prompts."api-key" = {
        description = "Immich API key for immich-face-to-album (person.read, asset.read, album.read, albumAsset.create) — must NOT be blank";
        type = "hidden";
      };
      runtimeInputs = [pkgs.coreutils];
      # Bare key: the staging unit writes the `IMMICH_API_KEY=` itself.
      script = ''
        tr -d '\n' < "$prompts/api-key" > "$out/api-key"
      '';
    };

    clanarchy.containers.immich = {
      secrets."face-albums.env".IMMICH_API_KEY.file = gen.files."api-key".path;

      config = {...}: {
        systemd.services.immich-face-albums = {
          description = "Sync Immich people into their albums";
          after = ["immich-server.service"];
          requires = ["immich-server.service"];
          serviceConfig = {
            Type = "oneshot";
            # The module's static user; DynamicUser breaks on this host's
            # impermanent rootfs (STATE_DIRECTORY ownership).
            User = "immich";
            Group = "immich";
            StateDirectory = "immich-face-albums";
            EnvironmentFile = envFile;
          };
          script =
            ''
              set -eu
              if [ -z "''${IMMICH_API_KEY:-}" ]; then
                echo "immich-face-albums: IMMICH_API_KEY is empty; run clan vars generate ernst" >&2
                exit 1
              fi
            ''
            + lib.concatMapStringsSep "\n" runOne faceAlbums;
        };

        systemd.timers.immich-face-albums = {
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
