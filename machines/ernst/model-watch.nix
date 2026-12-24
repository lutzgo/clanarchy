# machines/ernst/model-watch.nix — a notice when a model that could replace the resident one appears.
#
# lgo, 2026-12-24: "Can I have a notice on model upgrades?"  Daily, model-watch.py lists the newest
# GGUF uploads on Hugging Face, keeps those whose name says they fit the 7900 XTX next to the TV's
# reserve and are not on disk, and announces each once on the ntfy topic every other ernst alert
# uses (fleet-prebuild's pattern, same token).  It downloads nothing and changes nothing: an upgrade
# is still a measured bake-off and a PR (clan.nix, "ernst: the model set").
#
# The first run remembers what exists and announces none; seen ids live in /srv/state/model-watch.
{
  config,
  lib,
  pkgs,
  ...
}: let
  stateDir = "/srv/state/model-watch";
  ntfy = config.clanarchy.zfs.ntfy;
  ntfyTokenFile =
    if ntfy.auth.enable
    then config.clan.core.vars.generators.zfs-ntfy-token.files."token".path
    else "";

  # notify TITLE BODY CLICK-URL
  notify = pkgs.writeShellApplication {
    name = "model-watch-notify";
    runtimeInputs = with pkgs; [curl coreutils];
    text = ''
      title=$1 msg=$2 click=$3
      url_file=${config.clan.core.vars.generators.zfs-ntfy.files."url".path}
      [ -r "$url_file" ] || { echo "(no ntfy var) $title: $msg"; exit 0; }
      split=$(${ntfy.splitScript} "$url_file") || { echo "(ntfy url unusable) $title: $msg"; exit 0; }
      auth=()
      token_file=${lib.escapeShellArg ntfyTokenFile}
      if [ -n "$token_file" ] && [ -r "$token_file" ]; then
        auth=(-H "Authorization: Bearer $(tr -d '[:space:]' < "$token_file")")
      fi
      curl -fsS -m 15 --retry 3 --retry-all-errors --retry-delay 5 "''${auth[@]}" \
        -H "Title: $title" -H "Tags: robot" -H "Click: $click" \
        --data-binary "$msg" "''${split% *}/''${split#* }" > /dev/null
    '';
  };
in {
  systemd.services.model-watch = {
    description = "Announce new local models that could replace the resident one";
    after = ["srv-state.mount" "network-online.target"];
    wants = ["network-online.target"];
    environment = {
      STATE = "${stateDir}/seen.json";
      MODELS_DIR = "/srv/state/local-ai/models";
      NOTIFY = lib.getExe notify;
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStartPre = ["+${pkgs.coreutils}/bin/install -d -m 0700 ${stateDir}"];
      ExecStart = "${pkgs.python3}/bin/python3 ${./model-watch.py}";
      TimeoutStartSec = "5m";
    };
  };

  systemd.timers.model-watch = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "daily";
      RandomizedDelaySec = "2h";
      Persistent = true;
    };
  };
}
