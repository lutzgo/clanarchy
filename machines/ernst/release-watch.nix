# machines/ernst/release-watch.nix — a notice when a pinned upstream publishes a new release.
#
# lgo, 2027-01-02: "a notification on a new [t3mujinpack] release". Daily, this asks GitHub for
# each watched repository's releases and announces every tag it has not seen before, once, on the
# ntfy topic every other ernst alert uses (model-watch's pattern, same token). It downloads and
# changes nothing: the pins stay where they are, and a bump is a PR.
#
# t3mujinpack's pin is read from modules/users/lgo/t3mujinpack.json, the file darktable.nix
# fetches from, so the notice names the version a new release would replace. Its site said in
# 2025 that a release is "near" after v0.6.0 (2020); a new one rewrites the styles onto newer
# darktable modules, which changes their look, so it is a decision, not a routine update.
#
# The first run for a repository remembers the releases that exist and announces none. Seen tags
# live in /srv/state/release-watch/<owner>_<repo>.
{
  config,
  lib,
  pkgs,
  ...
}: let
  stateDir = "/srv/state/release-watch";

  t3mujinpack = lib.importJSON ../../modules/users/lgo/t3mujinpack.json;

  # owner/repo, pinned tag, where the pin lives, what it is, for the notice.
  watched = [
    {
      repo = "${t3mujinpack.owner}/${t3mujinpack.repo}";
      pinned = t3mujinpack.rev;
      pinFile = "modules/users/lgo/t3mujinpack.json";
      what = "darktable film styles";
    }
  ];

  ntfy = config.clanarchy.zfs.ntfy;
  ntfyTokenFile =
    if ntfy.auth.enable
    then config.clan.core.vars.generators.zfs-ntfy-token.files."token".path
    else "";

  watch = pkgs.writeShellApplication {
    name = "release-watch";
    runtimeInputs = with pkgs; [curl jq coreutils];
    text = ''
      # notify TITLE BODY CLICK-URL
      notify() {
        local title=$1 msg=$2 click=$3 split url_file token_file
        url_file=${config.clan.core.vars.generators.zfs-ntfy.files."url".path}
        [ -r "$url_file" ] || { echo "(no ntfy var) $title: $msg"; return 0; }
        split=$(${ntfy.splitScript} "$url_file") || { echo "(ntfy url unusable) $title: $msg"; return 0; }
        local auth=()
        token_file=${lib.escapeShellArg ntfyTokenFile}
        if [ -n "$token_file" ] && [ -r "$token_file" ]; then
          auth=(-H "Authorization: Bearer $(tr -d '[:space:]' < "$token_file")")
        fi
        curl -fsS -m 15 --retry 3 --retry-all-errors --retry-delay 5 "''${auth[@]}" \
          -H "Title: $title" -H "Tags: package" -H "Click: $click" \
          --data-binary "$msg" "''${split% *}/''${split#* }" > /dev/null
      }

      # check REPO PINNED PINFILE WHAT
      check() {
        local repo=$1 pinned=$2 pinfile=$3 what=$4 state releases tag url pre n=0
        state="${stateDir}/''${repo//\//_}"
        # A fetch failure fails the unit, like model-watch: better a failed unit than a
        # watch that silently stopped watching.
        releases=$(curl -fsS -m 30 --retry 3 --retry-all-errors --retry-delay 10 \
          -H "Accept: application/vnd.github+json" \
          "https://api.github.com/repos/$repo/releases?per_page=30" |
          jq -r '.[] | select(.draft | not) | [.tag_name, .html_url, (.prerelease | tostring)] | @tsv')
        if [ ! -e "$state" ]; then
          cut -f1 <<< "$releases" > "$state"
          echo "$repo: first run, remembered $(wc -l < "$state") release(s), announced none"
          return 0
        fi
        while IFS=$'\t' read -r tag url pre; do
          [ -n "$tag" ] || continue
          grep -qxF -- "$tag" "$state" && continue
          local kind="release"
          [ "$pre" = true ] && kind="pre-release"
          notify "$repo $tag" \
            "New $kind of $what. Pinned: $pinned in $pinfile. A bump is a PR: compare the look first." \
            "$url"
          echo "$tag" >> "$state"
          echo "$repo: announced $kind $tag"
          n=$((n + 1))
        done <<< "$releases"
        [ "$n" -gt 0 ] || echo "$repo: nothing new (pinned $pinned)"
      }

      ${lib.concatMapStrings (w: ''
          check ${lib.escapeShellArgs [w.repo w.pinned w.pinFile w.what]}
        '')
        watched}
    '';
  };
in {
  systemd.services.release-watch = {
    description = "Announce new releases of pinned upstreams";
    after = ["srv-state.mount" "network-online.target"];
    wants = ["network-online.target"];
    serviceConfig = {
      Type = "oneshot";
      ExecStartPre = ["+${pkgs.coreutils}/bin/install -d -m 0700 ${stateDir}"];
      ExecStart = lib.getExe watch;
      TimeoutStartSec = "5m";
    };
  };

  systemd.timers.release-watch = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "daily";
      RandomizedDelaySec = "2h";
      Persistent = true;
    };
  };
}
