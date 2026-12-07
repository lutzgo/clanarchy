# btrfs impermanence backend — active when `clanarchy.rootfs = "btrfs"`.
# The option and the shared persist/stage-1 bits live in modules/rootfs.nix;
# the ZFS sibling is modules/zfs-impermanence.nix.
#
# Behaviourally equivalent to the ZFS backend: both `@root` and `@home` are
# blanked on every boot, so only state declared through
# `environment.persistence` survives.  One rule across the fleet — a Deck
# is not an excuse for a machine whose contents nobody can account for.
#
# The game library therefore lives on its own `@games` subvol, mounted
# outside the rollback path (default /games) and symlinked into the user's
# home — see machines/birte/deck.nix.  Keeping it out of `@home` means
# hundreds of GB of downloads are never rolled back, and lets it carry
# `nodatacow`, which `@home` should not have.  Mounting it *outside* home
# also matters because the persisted `.local/share` is an impermanence
# bind-mount: a subvol mounted underneath that path would be shadowed by
# the bind and silently disappear.
{
  config,
  lib,
  pkgs,
  utils,
  ...
}: let
  # disko names partitions `disk-<disk>-<partition>`.  The disk name is
  # per-machine and deliberately not "main" (see modules/disko/btrfs.nix for
  # why), so derive it from the disko config rather than hardcoding — a
  # hardcoded `disk-main-btrfs` would silently stop matching the moment a
  # machine picked its own name, and this unit runs in stage 1 where that is
  # expensive to debug.
  diskName = builtins.head (builtins.attrNames config.disko.devices.disk);

  # THE BTRFS MAY BE INSIDE A LUKS CONTAINER, and then the partlabel is NOT
  # the filesystem.
  #
  # With `enableEncryption`, `disk-<name>-btrfs` is the encrypted volume and
  # the filesystem lives at /dev/mapper/<luksName>. Mounting the partlabel
  # gets you:
  #
  #   mount: /btrfs_tmp: wrong fs type, bad option, bad superblock
  #   rollback.service: Main process exited, code=exited, status=32
  #
  # which is stage 1, so the machine still boots — with NO rollback, root and
  # home quietly persistent, and only `clanarchy-impermanence-check` to say
  # so afterwards. That is exactly how jens came up from its first LUKS
  # install on 2026-11-02. birte never hit it because birte is unencrypted.
  #
  # Read the luks name out of the disko config rather than taking it as an
  # option: disko already knows it, and a second source would drift.
  btrfsPartition = config.disko.devices.disk.${diskName}.content.partitions.btrfs.content;
  isLuks = (btrfsPartition.type or "") == "luks";
  # LVM on LUKS (`swapInLuks` in modules/disko/btrfs.nix): the LUKS mapping
  # is a physical volume, and the filesystem is its `root` LV.
  isLvm = isLuks && (btrfsPartition.content.type or "") == "lvm_pv";
  rootPart =
    if isLvm
    then "/dev/mapper/${btrfsPartition.content.vg}-root"
    else if isLuks
    then "/dev/mapper/${btrfsPartition.name}"
    else "/dev/disk/by-partlabel/disk-${diskName}-btrfs";

  # systemd's unit name for that device, e.g.
  # dev-disk-by\x2dpartlabel-disk\x2dbirte\x2dbtrfs.device
  rootPartUnit = "${utils.escapeSystemdPath rootPart}.device";
in {
  config = lib.mkIf (config.clanarchy.rootfs == "btrfs") {
    boot.supportedFilesystems = ["btrfs" "exfat" "ntfs" "vfat"];

    # Roll @root and @home back to their blank snapshots on every boot
    # (stage 1).
    #
    # The blank snapshots are seeded automatically on first boot rather than
    # by a manual post-install step (which the ZFS backend does require).
    # That is deliberate: this deletes a subvolume before restoring it, so a
    # missing `-blank` snapshot would leave the machine with no root subvol
    # at all — unbootable, in stage 1, on a handheld with no easy console.
    # Seeding in-band makes that state unreachable.
    #
    # Unit name matches the ZFS backend's on purpose: modules/vm-variant.nix
    # disables `boot.initrd.systemd.services.rollback` by name so build-vm
    # works for either backend without special-casing.
    boot.initrd.systemd.services.rollback = lib.mkIf config.clanarchy.impermanence.rollback.enable {
      description = "Rollback btrfs @root and @home to blank";
      wantedBy = ["initrd.target"];
      # The by-partlabel symlink is created by udev, and `DefaultDependencies
      # = no` strips the implicit ordering that would otherwise wait for it.
      # Without this the unit runs too early and dies with
      #   mount: special device /dev/disk/by-partlabel/disk-…-btrfs does not
      #   exist.
      #
      # Depend on the device unit itself rather than initrd-root-device.target:
      # it names exactly the symlink the script dereferences, so the ordering
      # cannot be satisfied by some other device showing up first. `requires`
      # rather than `wants` — with no device there is nothing sane to do, and
      # failing here is safe now that the script no longer deletes anything
      # before its replacement exists.
      # AFTER THE RESUME ATTEMPT, or a resume corrupts the filesystem: the
      # hibernated kernel still has @root and @home mounted, and this script
      # moves both aside. An unencrypted swap appears seconds before the LUKS
      # prompt is answered, which hid the missing order; swap inside LUKS
      # appears at the same moment as the root, and the two would race.
      # Ordering only — a no-op when the resume unit is not in the transaction.
      after = [rootPartUnit "systemd-hibernate-resume.service"];
      requires = [rootPartUnit];
      before = ["sysroot.mount"];
      unitConfig.DefaultDependencies = "no";
      serviceConfig.Type = "oneshot";
      script = ''
        set -eu
        keep=${toString config.clanarchy.impermanence.keepPrevious}
        stamp=$(date -u +%Y%m%dT%H%M%SZ)
        mkdir -p /btrfs_tmp
        # `-t btrfs` is not optional. Without it mount has to autodetect the
        # type, which needs libblkid's superblock probes — absent from the
        # minimal initrd — and the unit dies with
        #   mount: /btrfs_tmp: no valid filesystem type specified.
        # which reads like a broken device and is not one.
        mount -t btrfs -o subvolid=5 ${rootPart} /btrfs_tmp

        # btrfs refuses to delete a subvolume that still contains subvolumes,
        # so clear any nested ones first.  `subvolume list -o` prints paths
        # relative to the filesystem root in field 9.  @games is a top-level
        # sibling, not nested under either target, so it is never touched.
        delete_tree() {
          target="$1"
          [ -e "$target" ] || return 0
          btrfs subvolume list -o "$target" | cut -f9 -d' ' |
            while read -r nested; do
              btrfs subvolume delete "/btrfs_tmp/$nested" || true
            done
          btrfs subvolume delete "$target"
        }

        for sub in @root @home; do
          if [ ! -e "/btrfs_tmp/$sub-blank" ]; then
            # First boot after install: the subvol is the pristine
            # freshly-installed state, so capture it as the baseline and
            # leave it in place.
            btrfs subvolume snapshot "/btrfs_tmp/$sub" "/btrfs_tmp/$sub-blank"
            continue
          fi

          # Reclaim a leftover from a previous interrupted run.
          delete_tree "/btrfs_tmp/$sub-old"

          # Move the live subvolume aside rather than deleting it outright.
          # The previous shape deleted $sub and only then recreated it from
          # $sub-blank, so any failure in between left the machine with no
          # root subvolume at all — unbootable, in stage 1, on a handheld
          # with no keyboard. This way $sub is absent only for the duration
          # of a rename, and if the snapshot below fails the previous root is
          # still on disk as $sub-old and can be renamed back from an
          # installer.
          if [ -e "/btrfs_tmp/$sub" ]; then
            mv "/btrfs_tmp/$sub" "/btrfs_tmp/$sub-old"
          fi

          btrfs subvolume snapshot "/btrfs_tmp/$sub-blank" "/btrfs_tmp/$sub"

          # `btrfs subvolume snapshot` does not recurse into nested
          # subvolumes. systemd makes /var/lib/machines and /var/lib/portables
          # subvolumes on btrfs, and /var/tmp and /srv end up as subvolumes
          # too, so the snapshot contains a *stub* at each of those paths: an
          # empty directory with inode 2 whose mode is 0755 and which silently
          # ignores chmod — the call returns success and changes nothing.
          #
          # A 0755 /var/tmp breaks every service with PrivateTmp=true, because
          # systemd cannot set up the private instance. That is dbus-broker,
          # systemd-logind, nscd, avahi, bluetooth, wpa_supplicant and more,
          # all failing with "Failed to spawn 'start' task: Operation not
          # permitted" — which reads like a permissions or resource problem
          # and is neither. With dbus and logind down there is no session and
          # no sshd, so the machine is a black screen that cannot be logged
          # into. birte spent an evening in that state.
          #
          # Stubs cannot be repaired in place; they have to be removed and
          # recreated as ordinary directories with the right mode.
          if [ "$sub" = "@root" ]; then
            # /tmp too: tmpfiles' `q /tmp` makes it a subvolume when it is
            # missing at that point, which a test install produced and the
            # clan installer happens not to (tests/vm/impermanence.nix).
            for spec in "tmp 1777" "var/tmp 1777" "srv 0755" \
                        "var/lib/machines 0700" "var/lib/portables 0700"; do
              set -- $spec
              p="/btrfs_tmp/$sub/$1"
              [ -d "$p" ] || continue
              rmdir "$p" 2>/dev/null || continue   # non-empty means it is real
              mkdir -m "$2" "$p"
            done
          fi

          # Only now that the replacement exists is it safe to reclaim — or,
          # with keepPrevious, to keep: a rename into old-roots/, nested
          # subvolumes and all, then the oldest beyond the limit go. The
          # name is this boot's time, which sorts; a clash gets the pid.
          if [ "$keep" -gt 0 ] && [ -e "/btrfs_tmp/$sub-old" ]; then
            mkdir -p /btrfs_tmp/old-roots
            dest="/btrfs_tmp/old-roots/$sub-$stamp"
            [ -e "$dest" ] && dest="$dest-$$"
            mv "/btrfs_tmp/$sub-old" "$dest"
            ls -1d /btrfs_tmp/old-roots/"$sub"-* | sort | head -n -"$keep" |
              while read -r old; do delete_tree "$old"; done
          else
            delete_tree "/btrfs_tmp/$sub-old"
          fi
        done

        umount /btrfs_tmp
      '';
    };

    # The kept roots and homes, read-only. The top level of the filesystem
    # is not mounted anywhere in normal operation, which is the point: the
    # old state cannot be written to by accident and is out of every path.
    #   clanarchy-rolled-back          mount (ro) and list, newest last
    #   clanarchy-rolled-back umount
    environment.systemPackages = lib.mkIf (config.clanarchy.impermanence.keepPrevious > 0) [
      (pkgs.writeShellApplication {
        name = "clanarchy-rolled-back";
        runtimeInputs = [pkgs.util-linux pkgs.coreutils];
        text = ''
          mnt=/run/clanarchy-rolled-back
          if [ "''${1:-}" = umount ]; then
            umount "$mnt" && rmdir "$mnt"
            exit
          fi
          if ! mountpoint -q "$mnt"; then
            mkdir -p "$mnt"
            mount -t btrfs -o subvolid=5,ro ${rootPart} "$mnt"
          fi
          if [ ! -d "$mnt/old-roots" ]; then
            echo "nothing kept yet: old-roots/ appears after the first rollback"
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

    # Post-boot tripwire, mirroring the ZFS backend's.
    #
    # It matters more here, not less: the btrfs rollback seeds its own blank
    # snapshots, so a first boot where the unit fails leaves the machine with
    # *no* baseline at all and nothing in `systemctl --failed` to say so —
    # initrd unit failures do not carry into the booted system's state.  That
    # is exactly how ernst went a month without impermanence.
    #
    # A failing unit is deliberate: it surfaces in `systemctl --failed` and in
    # the tail of every deploy ("warning: the following units failed: …").
    # Only meaningful when something actually rolls back. With the rollback
    # disabled the snapshots can still be present — birte's are, left over
    # from the boot that seeded them — and this unit would go green while
    # nothing whatsoever is impermanent. Green must not be reachable in a
    # state the machine is not actually in.
    systemd.services.clanarchy-impermanence-check = lib.mkIf config.clanarchy.impermanence.rollback.enable {
      description = "Verify the btrfs rollback snapshots this machine depends on exist";
      wantedBy = ["multi-user.target"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [pkgs.btrfs-progs];
      script = ''
        # `-a` prefixes top-level paths with <FS_TREE>/; strip it so the
        # names compare equal to the @root-blank / @home-blank we create.
        subvols=$(btrfs subvolume list -a / | sed 's|.*[[:space:]]path ||; s|^<FS_TREE>/||')

        missing=""
        for sub in @root @home; do
          printf '%s\n' "$subvols" | grep -qx -- "$sub-blank" \
            || missing="$missing $sub-blank"
        done

        if [ -n "$missing" ]; then
          echo "Missing rollback snapshot(s):$missing" >&2
          echo "This machine's root is NOT impermanent — anything written" >&2
          echo "outside /persist survives reboots, contrary to the fleet's" >&2
          echo "design and to what the docs claim." >&2
          echo "" >&2
          echo "The initrd rollback unit seeds these itself on first boot, so" >&2
          echo "their absence means that unit failed. Check:" >&2
          echo "  journalctl -b -u rollback" >&2
          exit 1
        fi

        echo "rollback snapshots present: @root-blank @home-blank"
      '';
    };
  };
}
