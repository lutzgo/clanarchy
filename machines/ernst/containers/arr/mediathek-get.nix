# machines/ernst/containers/arr/mediathek-get.nix — `mediathek-get`.
#
# Mediathek episodes MediathekArr misses or would misnumber, downloaded and handed to
# Sonarr as the episode the operator confirmed.  Usage and the reason it
# exists: docs/guides/mediathek.md.  Body: ../../mediathek-get.py.
#
# INSIDE container@arr, because that is where Sonarr's API key is staged
# (/run/arr-api-keys, by arr-api-keys.service) and where every other consumer
# of it runs.  The host gets a wrapper of the same name, so the operator
# types `mediathek-get …` on ernst like any other tool.
#
# Downloads land in /srv/media/torrents/mediathek/manual: MediathekArr's own
# tree, on the same dataset as the library, so Sonarr's import is a rename.
#
# THIS FILE CO-DEFINES containers.arr — see ./common.nix.
{pkgs, ...}: {
  containers.arr.config = {
    pkgs,
    lib,
    ...
  }: let
    tool = pkgs.writers.writePython3Bin "mediathek-get" {flakeIgnore = ["E501" "W503"];} (builtins.replaceStrings ["@curl@" "@ffmpeg@" "@ffprobe@"] [
      "${pkgs.curl}/bin/curl"
      "${pkgs.ffmpeg-headless}/bin/ffmpeg"
      "${pkgs.ffmpeg-headless}/bin/ffprobe"
    ] (builtins.readFile ../../mediathek-get.py));
  in {
    environment.systemPackages = [tool];

    # The wish list (`mediathek-get want …`), checked daily.  The list lives
    # in /var/lib/mediathek-get, inside the container root, which is on
    # zroot/persist (/var/lib/nixos-containers) and survives reboots.
    # `journalctl -M arr -u mediathek-get-watch` shows what each run found.
    systemd.services.mediathek-get-watch = {
      description = "Fetch wanted Mediathek episodes that have appeared";
      after = ["network-online.target" "sonarr.service" "arr-api-keys.service"];
      wants = ["network-online.target"];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe tool} watch";
        Nice = 10;
        IOSchedulingClass = "idle";
      };
    };
    systemd.timers.mediathek-get-watch = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = "07:45";
        Persistent = true;
        RandomizedDelaySec = "10m";
      };
    };
  };

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "mediathek-get" ''
      exec ${pkgs.nixos-container}/bin/nixos-container run arr -- mediathek-get "$@"
    '')
  ];
}
