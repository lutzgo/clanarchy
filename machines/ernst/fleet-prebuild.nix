# machines/ernst/fleet-prebuild.nix — build every machine before anyone deploys it.
#
# Every half hour: if main or the newest chore/flake-update-* branch has a
# commit this has not tried, build all machines' toplevels from it and pin
# them as GC roots under /srv/state/fleet-prebuild/roots. Harmonia
# (modules/nix-cache.nix) then serves them, so a laptop deploy downloads
# instead of dispatching builds. The weekly update PR gets an ntfy pass/fail
# on the topic every other ernst alert uses; main reports only failures.
#
# Fetches the public repo anonymously (github: flake ref, pinned to the
# commit), so it needs no credential and cannot push.
#
# The roots are one per (ref, machine) and replaced each run: at most two
# generations of the fleet are pinned here, and the weekly `nh clean`
# (modules/nix-maintenance.nix; it only reaps result*/direnv roots) cannot take
# a prebuilt closure before it is deployed.
{
  config,
  lib,
  pkgs,
  ...
}: let
  stateDir = "/srv/state/fleet-prebuild";
  ntfy = config.clanarchy.zfs.ntfy;
  ntfyTokenFile =
    if ntfy.auth.enable
    then config.clan.core.vars.generators.zfs-ntfy-token.files."token".path
    else "";

  prebuild = pkgs.writeShellApplication {
    name = "clanarchy-fleet-prebuild";
    runtimeInputs = with pkgs; [config.nix.package git curl gawk gnugrep coreutils];
    text = ''
      REPO=https://github.com/lutzgo/clanarchy
      REPO_FLAKE=github:lutzgo/clanarchy
      STATE=${stateDir}
      # Of ernst's 8 build slots: leave room for laptops' remote builds,
      # which arrive whenever someone deploys.
      MAX_JOBS=4
      NTFY_SPLIT=${ntfy.splitScript}
      NTFY_URL_FILE=${config.clan.core.vars.generators.zfs-ntfy.files."url".path}
      NTFY_TOKEN_FILE=${lib.escapeShellArg ntfyTokenFile}

      ${builtins.readFile ./fleet-prebuild.sh}
    '';
  };
in {
  # On PATH for `clanarchy-fleet-prebuild status` and `--force`.
  environment.systemPackages = [prebuild];

  systemd.services.fleet-prebuild = {
    description = "Prebuild every machine from main and the weekly flake update";
    # A deploy must not restart (and so abandon) a build that is hours into
    # a kernel; the next timer run picks up the new script anyway.
    restartIfChanged = false;
    after = ["srv-state.mount" "network-online.target"];
    wants = ["network-online.target"];
    path = [pkgs.openssh]; # git's ssh fallback; https is what is used
    environment.HOME = "${stateDir}/home"; # nix's fetcher cache, git's config
    serviceConfig = {
      Type = "oneshot";
      # `+` and not tmpfiles: a `d` rule can run before zdata is mounted.
      ExecStartPre = ["+${pkgs.coreutils}/bin/install -d -m 0700 ${stateDir} ${stateDir}/home"];
      ExecStart = lib.getExe prebuild;
      # A cold build of the whole fleet (birte's Valve kernel included) is
      # hours, not minutes.
      TimeoutStartSec = "8h";
      # Root runs nix against the store directly, so its builders live in
      # THIS cgroup and these apply to them: services and the laptops'
      # remote builds come first.
      Nice = 19;
      CPUWeight = 20;
      IOSchedulingClass = "idle";
    };
  };

  systemd.timers.fleet-prebuild = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "*:00/30";
      RandomizedDelaySec = "5m";
      Persistent = true;
    };
  };
}
