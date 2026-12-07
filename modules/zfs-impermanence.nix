# ZFS impermanence backend — active when `clanarchy.rootfs = "zfs"` (the
# fleet default).  The option itself and the shared persist/stage-1 bits
# live in modules/rootfs.nix; the btrfs sibling is
# modules/btrfs-impermanence.nix.
{
  config,
  lib,
  pkgs,
  ...
}: let
  # The datasets rolled back on every boot. Kept in one place so the stage-1
  # rollback and the post-boot check below cannot disagree about the set.
  rollbackDatasets = ["zroot/root" "zroot/home"];
in {
  config = lib.mkIf (config.clanarchy.rootfs == "zfs") {
    boot.supportedFilesystems = ["zfs" "exfat" "ntfs" "vfat"];
    boot.zfs.forceImportRoot = false;

    # Roll back root and home to @blank ZFS snapshots on every boot (stage 1).
    # Create the snapshots once after initial install:
    #   zfs snapshot zroot/root@blank && zfs snapshot zroot/home@blank
    #
    # ── Why this is not just `zfs rollback … || true` ─────────────────────────
    # It used to be, and that hid a broken invariant on ernst for a month: the
    # @blank snapshots had never been created, `|| true` made a missing
    # snapshot indistinguishable from a successful rollback, and the machine
    # quietly accumulated state outside /persist since install.  Nothing
    # anywhere said so — the docs described ernst as rolling back, and it was
    # only noticed because a stale symlink survived a reboot it should not
    # have.
    #
    # So the two failure cases are now separated:
    #
    #   * snapshot missing  — cannot be fixed from the initrd, and hard-failing
    #     here would leave an unbootable machine (notably on a fresh install,
    #     before anyone has had the chance to run `zfs snapshot`).  Warn
    #     loudly and carry on; the check unit below turns it into a *visible,
    #     failed* unit once userspace is up.
    #   * rollback itself failed — a real problem (pool trouble, a clone
    #     holding the snapshot).  That now aborts instead of being swallowed.
    boot.initrd.systemd.services.rollback = lib.mkIf config.clanarchy.impermanence.rollback.enable {
      description = "Rollback ZFS datasets to blank";
      wantedBy = ["initrd.target"];
      after = ["zfs-import-zroot.service"];
      before = ["sysroot.mount"];
      unitConfig.DefaultDependencies = "no";
      serviceConfig.Type = "oneshot";
      script = ''
        set -u
        keep=${toString config.clanarchy.impermanence.keepPrevious}
        stamp=$(date -u +%Y%m%dT%H%M%SZ)
        tab=$(printf '\t')

        # Keep $1's current state as <pool>/old-roots/<name>-<stamp> and give
        # $1 a fresh copy of @blank. `zfs rollback -r` cannot do this: it
        # destroys every snapshot newer than @blank, so the state is
        # renamed away instead, @blank is cloned back under the old name and
        # promoted (which moves @blank, and the snapshots before it, onto the
        # new dataset). Returns non-zero with everything undone, and the
        # caller falls back to the plain rollback: a failure here must never
        # leave the machine without its root.
        keep_and_reset() {
          ds=$1
          pool=''${ds%%/*}
          old="$pool/old-roots/''${ds#*/}-$stamp"
          zfs list -H -o name "$old" > /dev/null 2>&1 && old="$old-$$"

          zfs list -H -o name "$pool/old-roots" > /dev/null 2>&1 \
            || zfs create -o canmount=off -o mountpoint=none "$pool/old-roots" \
            || return 1

          # The clone gets the dataset's own (local) properties back —
          # mountpoint, com.sun:auto-snapshot — except canmount: it is
          # created noauto so that `zfs clone` never mounts a `/` over the
          # initrd's own root. sysroot.mount mounts it explicitly either way.
          props=$(zfs get -H -s local -o property,value all "$ds") || return 1
          set --
          while IFS="$tab" read -r p v; do
            [ -n "$p" ] && [ "$p" != canmount ] && set -- "$@" -o "$p=$v"
          done <<EOF
        $props
        EOF

          zfs rename -u "$ds" "$old" || return 1
          if ! { zfs clone -o canmount=noauto "$@" "$old@blank" "$ds" && zfs promote "$ds"; }; then
            echo "clanarchy: keeping $ds failed; undoing and rolling back instead"
            zfs destroy "$ds" 2> /dev/null
            zfs rename -u "$old" "$ds"
            return 1
          fi

          # The kept state: never mounted by anything (legacy + noauto), never
          # written (readonly), never snapshotted by zfs-auto-snapshot, and
          # nothing on it runs if it is mounted by hand (exec/setuid/devices).
          zfs set canmount=noauto mountpoint=legacy readonly=on exec=off setuid=off devices=off "$old"
          zfs inherit com.sun:auto-snapshot "$old" 2> /dev/null

          # No grep in the initrd (measured: "grep: command not found", and
          # the pipeline still exited 0) — the filter is a shell `case`.
          prefix="$pool/old-roots/''${ds#*/}-"
          zfs list -H -o name -d 1 "$pool/old-roots" | while read -r d; do
            case $d in "$prefix"*) echo "$d" ;; esac
          done | sort | head -n -"$keep" | while read -r gone; do zfs destroy -r "$gone"; done
          return 0
        }

        for ds in ${lib.escapeShellArgs rollbackDatasets}; do
          if zfs list -H -o name -t snapshot "$ds@blank" > /dev/null 2>&1; then
            if [ "$keep" -gt 0 ] && keep_and_reset "$ds"; then
              continue
            fi
            zfs rollback -r "$ds@blank"
          else
            echo "clanarchy: WARNING — $ds@blank does not exist."
            echo "clanarchy: $ds is NOT being rolled back; this machine is"
            echo "clanarchy: accumulating state outside /persist."
            echo "clanarchy: create it with:  zfs snapshot $ds@blank"
          fi
        done
      '';
    };

    # The kept roots and homes, read-only, laid out as on btrfs so the same
    # commands work on both: old-roots/@root-<time>, old-roots/@home-<time>,
    # and the blank snapshots beside them as @root-blank, @home-blank.
    #   clanarchy-rolled-back          mount (ro) and list, newest last
    #   clanarchy-rolled-back umount
    environment.systemPackages = lib.mkIf (config.clanarchy.impermanence.keepPrevious > 0) [
      (pkgs.writeShellApplication {
        name = "clanarchy-rolled-back";
        runtimeInputs = [config.boot.zfs.package pkgs.util-linux pkgs.coreutils pkgs.gnugrep pkgs.findutils];
        text = ''
          mnt=/run/clanarchy-rolled-back
          if [ "''${1:-}" = umount ]; then
            # Several mounts BELOW $mnt (it is not one itself), deepest
            # first; then only empty directories go, so nothing that is
            # still mounted can be deleted.
            findmnt -rn -o TARGET | grep "^$mnt/" | sort -r | while read -r m; do umount "$m"; done
            [ -d "$mnt" ] && find "$mnt" -depth -type d -empty -delete
            exit 0
          fi
          mkdir -p "$mnt/old-roots"
          for ds in ${lib.escapeShellArgs rollbackDatasets}; do
            name=''${ds#*/}
            pool=''${ds%%/*}
            blank="$mnt/@$name-blank"
            mkdir -p "$blank"
            mountpoint -q "$blank" || mount -t zfs -o ro "$ds@blank" "$blank"
            zfs list -H -o name -d 1 "$pool/old-roots" 2> /dev/null | grep "^$pool/old-roots/$name-" |
              while read -r old; do
                dir="$mnt/old-roots/@$name-''${old##*/"$name"-}"
                mkdir -p "$dir"
                mountpoint -q "$dir" || mount -t zfs -o ro "$old" "$dir"
              done || true # no match is "nothing kept yet", not an error (pipefail)
          done
          if [ -z "$(ls -A "$mnt/old-roots")" ]; then
            echo "nothing kept yet: old-roots appear after the first rollback"
            exit 0
          fi
          echo "Earlier boots' roots and homes (boot time, UTC), read-only under $mnt/old-roots:"
          ls -1 "$mnt/old-roots"
          echo
          echo "  e.g. ls $mnt/old-roots/@home-<time>/<user>/"
          echo "  done: clanarchy-rolled-back umount"
        '';
      })
    ];

    # Post-boot tripwire for the case the initrd can only warn about.
    #
    # Deliberately a *failing* unit rather than a log line: a failed unit shows
    # up in `systemctl --failed` and, more usefully, in the tail of every
    # `nixos-rebuild switch` ("warning: the following units failed: …").  That
    # is the same channel that finally surfaced the ollama mount problem, and
    # it is the one people actually read.
    systemd.services.clanarchy-impermanence-check = {
      description = "Verify the ZFS rollback snapshots this machine depends on exist";
      wantedBy = ["multi-user.target"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [config.boot.zfs.package];
      script = ''
        missing=""
        for ds in ${lib.escapeShellArgs rollbackDatasets}; do
          zfs list -H -o name -t snapshot "$ds@blank" > /dev/null 2>&1 \
            || missing="$missing $ds@blank"
        done

        if [ -n "$missing" ]; then
          echo "Missing rollback snapshot(s):$missing" >&2
          echo "This machine's root is NOT impermanent — anything written" >&2
          echo "outside /persist survives reboots, contrary to the fleet's" >&2
          echo "design and to what the docs claim." >&2
          echo "" >&2
          echo "Create them (destroys nothing; snapshots the current state" >&2
          echo "as the new blank baseline, so do it on a freshly-installed" >&2
          echo "or deliberately-cleaned root):" >&2
          for s in $missing; do echo "  zfs snapshot $s" >&2; done
          exit 1
        fi

        echo "rollback snapshots present:${
          lib.concatMapStrings (d: " ${d}@blank") rollbackDatasets
        }"
      '';
    };
  };
}
