# `compositor-bench` — scripts/compositor-bench.sh with its dependencies, for
# the compositor trial on jens (docs/guides/compositor-trial.md). Imported by
# machines/jens/configuration.nix alongside the trial sessions; goes when the
# trial does.
{pkgs, ...}: {
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "compositor-bench";
      runtimeInputs = with pkgs; [
        coreutils
        gnused
        gawk
        procps # pgrep
        jq
        bc
        ffmpeg # the test clip, generated once
        mpv
        foot
        wayland-utils # wayland-info
        systemd # systemd-run, systemctl, busctl
        brightnessctl
        wlopm # panel power state per window
        power-profiles-daemon # powerprofilesctl: every run on "balanced"
      ];
      text = builtins.readFile ../../scripts/compositor-bench.sh;
    })
  ];
}
