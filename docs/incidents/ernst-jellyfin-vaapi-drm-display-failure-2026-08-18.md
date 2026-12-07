# ernst: Jellyfin VAAPI "failed to a DRM display", 2026-08-18 (resolved)

## What happened

After the move into an nspawn container, Jellyfin could not use the iGPU for
transcoding (`Failed to a DRM display for the given device`) and ran on
libx264. Now: 10-bit HEVC → `scale_vaapi` → `h264_vaapi` on the iGPU, 9.4×.

## Causes

1. **`/dev/dri` did not exist inside the container**, only the bind-mounted
   alias `/dev/jellyfin-igpu-render`. The alias opens fine, but libva/mesa
   re-derive the canonical `/dev/dri/renderD*` and `card*` names from the fd
   and look them up on disk. Reproduced in throwaway nspawn containers:
   alias only fails, adding `/dev/dri` works.
2. **`HardwareAccelerationType` had drifted to `none`** through the dashboard
   during the rollback. With the type at `none`, `EnableHardwareEncoding`
   does nothing: no error, no log line, no VAAPI attempt.

## Fixes

- `/dev/dri` is bound into the container (#50). Isolation holds: the device
  cgroup (`allowedDevices`, by major:minor) still keeps the 7900 XTX
  unopenable. Binding a node makes it visible, not usable.
  `modules/desktop/bigscreen.nix` had the same latent bug and was fixed too.
- `services.jellyfin` with `forceEncodingConfig = true` and
  `transcoding.*` (`machines/ernst/containers/jellyfin.nix`): encoding.xml is
  generated, so neither setting can drift. Dashboard edits to transcoding are
  discarded on restart (a timestamped backup is written first); the ~20
  elements the template omits are at Jellyfin's defaults, as before.
  The options are under `transcoding.*`, a sibling of
  `hardwareAcceleration.*`, which is easy to miss.

## Traps worth remembering

- **`nixos-container run` escapes the container's device cgroup**, so it
  reports every device openable. Probe through the container's own systemd:
  `nixos-container run jellyfin -- systemd-run --wait --pipe --quiet sh -c 'exec 3< /dev/dri/renderD128'`.
- **`No usable encoding profile found` is a pixel format, not a device**:
  H.264 encode is 8-bit only, so a hand-run test on HEVC Main 10 needs
  `-vf "scale_vaapi=w=1280:h=720:format=nv12"`.
- When hardware encoding "does nothing", check `HardwareAccelerationType`
  before the device plumbing.
