# ernst — storage layout:
#   zroot   mirror across 1× PM1643a + 1× PM1653 960 GB SAS SSDs (encrypted, system pool)
#   zdata   raidz1 across  6× PM1643a 15.36 TB SAS SSDs (encrypted, data pool)
#
# Both pools use aes-256-gcm.  zroot is unlocked with a passphrase prompt in
# stage 1.  zdata is unlocked in stage 2 by zfs-import-zdata.service, which
# reads a 32-byte raw key from a keyfile on zroot (/persist/zdata.key) — one
# interactive prompt per boot, no console needed for the bulk pool.  See
# `boot.zfs.extraPools` in machines/ernst/configuration.nix and the Phase 4
# one-time-setup docs.  The `keyformat = "passphrase"` / `keylocation =
# "prompt"` set on the pool below is the INITIAL install-time value; after
# `zfs change-key -o keyformat=raw -o keylocation=file:///persist/zdata.key
# zdata` the on-pool metadata is the source of truth (disko does not manage
# it after install).
#
# Before installing:
#   ssh root@<installer-ip>
#   ls -l /dev/disk/by-id/
# and replace every CHANGEME-… below with a real stable disk-id path.
#
# ESP + swap live only on system-a.  If system-a's disk dies you can boot a
# recovery USB, `dd` the ESP partition over from a backup, or extend this file
# later with a second ESP + boot.loader.systemd-boot.mirroredBoots.  Swap is
# 16 GB and randomly-encrypted at every boot — the key never persists, so
# hibernation is not supported.
#
# ── mirroredBoots preparation (currently commented out) ────────────────────
# The commented ESP block under `disk.system-b.content.partitions.ESP` below
# is the future layout: a second 1G ESP on system-b so a slot-12 loss no
# longer takes /boot with it (see docs/incidents/ernst-slot12-drop-2026-08-11.md).
#
# Disko does NOT reconcile partition tables on running systems, so
# uncommenting alone does nothing — the partition must be created at
# install time.  Activation procedure, in order:
#
#   1. Uncomment the `ESP` block inside `disk.system-b.content.partitions`
#      below.  Bump its `priority` if system-b's `zfs` partition needs to be
#      shifted (currently it occupies 100% of the disk, so shrink or
#      re-provision — see step 3).
#   2. Uncomment the matching `boot.loader.systemd-boot.mirroredBoots`
#      block in `machines/ernst/configuration.nix`.
#   3. Reinstall system-b's disk (or the whole machine if reinstalling
#      anyway) so disko lays down the new partition table.  Case B of
#      `docs/runbooks/ernst-zroot-drive-replacement.md` becomes the
#      relevant flow when only system-b is being reprovisioned.
#   4. Copy the current ESP contents from system-a to system-b's new ESP
#      and re-run `nixos-rebuild switch` so systemd-boot writes matching
#      entries into both.
{...}: {
  disko.devices = {
    # ── System pool: 2× 960 GB SAS SSD, mirrored ─────────────────────────────
    disk.system-a = {
      type = "disk";
      device = "/dev/disk/by-id/wwn-0x50025380a5914360"; # PM1653 960G  S6M1NN0Y901370
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            size = "1G";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              extraArgs = ["-n" "ESP"];
              mountOptions = ["umask=0077"];
            };
          };
          swap = {
            size = "16G";
            content = {
              type = "swap";
              randomEncryption = true;
              discardPolicy = "both";
            };
          };
          zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "zroot";
            };
          };
        };
      };
    };

    disk.system-b = {
      type = "disk";
      device = "/dev/disk/by-id/wwn-0x5002538b722787f0"; # PM1643a 960G  S5G1NC0T203063
      content = {
        type = "gpt";
        partitions = {
          # ── mirroredBoots follow-up (see header comment) ────────────
          # Uncomment this ESP block at next reinstall of system-b to
          # activate the mirrored /boot layout.  Also uncomment the
          # matching mirroredBoots wiring in configuration.nix.
          #
          # ESP = {
          #   size = "1G";
          #   type = "EF00";
          #   content = {
          #     type         = "filesystem";
          #     format       = "vfat";
          #     mountpoint   = "/boot2";
          #     extraArgs    = [ "-n" "ESP2" ];
          #     mountOptions = [ "umask=0077" ];
          #   };
          # };

          zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "zroot";
            };
          };
        };
      };
    };

    # ── Data pool: 6× 15.36 TB SAS SSD, raidz1 ───────────────────────────────
    # Ordered by serial number for repeatability across re-installs.
    disk.data-1 = {
      type = "disk";
      device = "/dev/disk/by-id/wwn-0x5002538b0213bbe0"; # PM1643a 15.36T  S5DENE0T100746
      content = {
        type = "gpt";
        partitions.zfs = {
          size = "100%";
          content = {
            type = "zfs";
            pool = "zdata";
          };
        };
      };
    };
    disk.data-2 = {
      type = "disk";
      device = "/dev/disk/by-id/wwn-0x5002538b0213bc20"; # PM1643a 15.36T  S5DENE0T100750
      content = {
        type = "gpt";
        partitions.zfs = {
          size = "100%";
          content = {
            type = "zfs";
            pool = "zdata";
          };
        };
      };
    };
    disk.data-3 = {
      type = "disk";
      device = "/dev/disk/by-id/wwn-0x5002538b0213bc30"; # PM1643a 15.36T  S5DENE0T100751
      content = {
        type = "gpt";
        partitions.zfs = {
          size = "100%";
          content = {
            type = "zfs";
            pool = "zdata";
          };
        };
      };
    };
    disk.data-4 = {
      type = "disk";
      device = "/dev/disk/by-id/wwn-0x5002538b0213bc80"; # PM1643a 15.36T  S5DENE0T100756
      content = {
        type = "gpt";
        partitions.zfs = {
          size = "100%";
          content = {
            type = "zfs";
            pool = "zdata";
          };
        };
      };
    };
    disk.data-5 = {
      type = "disk";
      device = "/dev/disk/by-id/wwn-0x5002538b0214e620"; # PM1643a 15.36T  S5DENE0T100909
      content = {
        type = "gpt";
        partitions.zfs = {
          size = "100%";
          content = {
            type = "zfs";
            pool = "zdata";
          };
        };
      };
    };
    disk.data-6 = {
      type = "disk";
      device = "/dev/disk/by-id/wwn-0x5002538b0311c2b0"; # PM1643a 15.36T  S5DENA0W101156
      content = {
        type = "gpt";
        partitions.zfs = {
          size = "100%";
          content = {
            type = "zfs";
            pool = "zdata";
          };
        };
      };
    };

    # ── zroot: mirror, encrypted, root filesystems ───────────────────────────
    zpool.zroot = {
      type = "zpool";
      mode = "mirror";

      rootFsOptions = {
        compression = "zstd";
        atime = "off";
        encryption = "aes-256-gcm";
        keyformat = "passphrase";
        keylocation = "prompt";
      };

      # com.sun:auto-snapshot on home/persist only — see the equivalent
      # comment in modules/disko/base.nix.  clan-core enables
      # services.zfs.autoSnapshot fleet-wide, but zfs-auto-snapshot only
      # acts on datasets carrying this property.  root is rolled back to
      # @blank every boot and /nix is reproducible, so neither is worth
      # snapshotting.
      datasets = {
        root = {
          type = "zfs_fs";
          mountpoint = "/";
        };
        nix = {
          type = "zfs_fs";
          mountpoint = "/nix";
        };
        home = {
          type = "zfs_fs";
          mountpoint = "/home";
          options = {
            mountpoint = "legacy";
            "com.sun:auto-snapshot" = "true";
          };
        };
        persist = {
          type = "zfs_fs";
          mountpoint = "/persist";
          options = {
            mountpoint = "legacy";
            "com.sun:auto-snapshot" = "true";
          };
        };
        tmp = {
          type = "zfs_fs";
          mountpoint = "/tmp";
        };
      };
    };

    # ── zdata: raidz1, encrypted, bulk-storage datasets ──────────────────────
    zpool.zdata = {
      type = "zpool";
      mode = "raidz1";

      rootFsOptions = {
        compression = "zstd";
        atime = "off";
        encryption = "aes-256-gcm";
        keyformat = "passphrase";
        keylocation = "prompt";
        # Pool is for bulk storage; do not auto-mount at /.
        mountpoint = "none";
      };

      # Datasets on the bulk pool.
      #
      # These declarations describe the intended layout for a fresh disko
      # install.  On the already-provisioned pool disko does NOT reconcile
      # — the datasets must be created once by hand from a matching runbook
      # (docs/guides/ernst-zdata-datasets.md).  After that the fileSystems
      # entries disko emits from the block below take over declaratively.
      #
      # Design constraint (not to be revisited): the arr suite, qBittorrent,
      # and every media library share ONE dataset — zdata/media — so that
      # hardlinks work across downloads/ and library/.  Downloads and library
      # are plain subdirectories under /srv/media, never sub-datasets.
      #
      # Compression + atime are inherited from rootFsOptions.  Encryption is
      # inherited too (single per-pool raw key on /persist/zdata.key).
      datasets = {
        # /srv/media — single hardlink domain for arr + qBittorrent + libraries.
        # recordsize=1M: finished media files are large and read sequentially
        #   by Jellyfin/Plex; the sustained sequential-read pattern dominates
        #   over the in-flight torrent piece writes, and 1M gives ~200 KiB per
        #   drive on a 6-wide raidz1 (a healthy stripe unit for the SAS SSDs).
        # exec/setuid/devices=off: media data must never execute or grant
        #   privilege — a compromised *arr container should not be able to
        #   stage a payload on the bulk pool and run it.
        # atime=off: pool-inherited, restated for local clarity.
        media = {
          type = "zfs_fs";
          mountpoint = "/srv/media";
          options = {
            mountpoint = "legacy";
            recordsize = "1M";
            exec = "off";
            setuid = "off";
            devices = "off";
            atime = "off";
          };
        };

        # /srv/state — per-service config/state (arr *.db, immich thumbs, …).
        #   Layout below: /srv/state/<service>.
        # recordsize left at 128K default (not restated): SQLite / config /
        #   small-file mixes are hurt by 1M — a 4K write becomes a 1M
        #   read-modify-write.  Default matches the 128K sqlite page pattern.
        # exec stays ON: some services drop helper scripts inside their state
        #   dir and invoke them (sonarr custom scripts, etc.); flipping exec
        #   off here would break that use case.
        # setuid/devices=off: no service needs either on its state dir.
        # com.sun:auto-snapshot=true: this is the one bulk dataset whose
        #   contents are irreplaceable — service databases and config, not
        #   re-downloadable media.  /srv/media and /srv/games deliberately
        #   stay opted out: both are large and re-acquirable, and frequent
        #   snapshots there would pin deleted media forever.
        state = {
          type = "zfs_fs";
          mountpoint = "/srv/state";
          options = {
            mountpoint = "legacy";
            setuid = "off";
            devices = "off";
            atime = "off";
            "com.sun:auto-snapshot" = "true";
          };
        };

        # /srv/games — future Steam library.  Created now so the properties
        # are set once at dataset birth; some (recordsize) cannot be changed
        # retroactively for existing data.
        # exec=on: game binaries MUST execute — this is the entire point of
        #   the dataset, and it deliberately differs from /srv/media where
        #   nothing on the pool should be runnable.
        # setuid/devices=off: nothing under a games library should ever need
        #   setuid or a device node; disable both defensively.
        games = {
          type = "zfs_fs";
          mountpoint = "/srv/games";
          options = {
            mountpoint = "legacy";
            setuid = "off";
            devices = "off";
            atime = "off";
          };
        };

        # /srv/roms — the ROM library RomM manages (containers/romm.nix), and
        # the master copy that Syncthing replicates to birte's RetroDECK.
        #
        # ITS OWN DATASET RATHER THAN A DIRECTORY UNDER /srv/games, and the
        # difference is the exec property.  /srv/games carries exec ON because
        # Steam and Questarr's PC games are binaries that must run.  A ROM is
        # data — an emulator reads it, nothing ever executes it — so putting
        # thousands of files downloaded from the internet on the one dataset in
        # this pool where files are allowed to run would be gratuitous.
        # containers/arr/ makes the same argument in the other direction
        # when it refuses to let `media` near /srv/games.
        #
        # recordsize=1M: dominated by large disc images.  ZFS uses variable
        #   block sizes up to recordsize, so the small cartridge ROMs are not
        #   padded out to 1M.  Cannot be changed retroactively — set at birth.
        # exec/setuid/devices=off: see above.
        # com.sun:auto-snapshot=true, and this is the one place this dataset
        #   differs from its neighbours /srv/media and /srv/games, which both
        #   opt out as large and re-acquirable.  A ROM library is neither:
        #   dumps are not re-downloadable on demand.  More to the point, the
        #   birte replica is SYNCTHING, and Syncthing is not a backup — it
        #   propagates deletions faithfully.  Snapshots are the only thing
        #   standing between an accidental delete and losing it on both
        #   machines within seconds.
        roms = {
          type = "zfs_fs";
          mountpoint = "/srv/roms";
          options = {
            mountpoint = "legacy";
            recordsize = "1M";
            exec = "off";
            setuid = "off";
            devices = "off";
            atime = "off";
            "com.sun:auto-snapshot" = "true";
          };
        };

        # /srv/unsorted — everything worth keeping off the retired Arch server
        # (tomala-server001) that is not media: photos, documents, ebooks,
        # audiobooks, per-person folders.  ~485 GB.
        #
        # Named "unsorted" deliberately.  It is a holding area, not a final
        # home: the contents arrived as one 26-directory tree accumulated over
        # a decade and want triaging into real locations later.  Naming it
        # after its state rather than its contents keeps that honest.
        #
        # recordsize=1M: dominated by audiobooks, photos and video.  ZFS uses
        #   variable block sizes up to recordsize, so the Documents/EBooks
        #   small files are not padded out to 1M.
        # exec/setuid/devices=off: archived user data, never executable — same
        #   reasoning as /srv/media.
        # acltype=posix: the source tree carries POSIX ACLs from the old box's
        #   Nextcloud/Samba setup.  With the ZFS default (acltype=off) rsync
        #   -A would silently drop them; set at dataset birth so nothing is
        #   lost in the copy, even though the ACLs reference uids that do not
        #   exist here and will most likely be flattened during triage.
        # com.sun:auto-snapshot=true: unlike /srv/media this is NOT
        #   re-acquirable.  It is the only remaining copy of the family's
        #   photos and documents once the Arch box is wiped.
        unsorted = {
          type = "zfs_fs";
          mountpoint = "/srv/unsorted";
          options = {
            mountpoint = "legacy";
            recordsize = "1M";
            exec = "off";
            setuid = "off";
            devices = "off";
            atime = "off";
            acltype = "posix";
            "com.sun:auto-snapshot" = "true";
          };
        };

        # /srv/gardens — SilverBullet knowledge bases, one per user
        #   (/srv/gardens/lgo, /srv/gardens/go).  Small: ~500 MB.
        #
        # Separate from /srv/unsorted because these are not unsorted at all —
        # they are live, actively edited, and the most irreplaceable thing
        # that came off the old server.  A future SilverBullet container on
        # ernst binds them directly.
        #
        # recordsize left at the 128K default: thousands of small markdown
        #   files, written a few KB at a time.  1M here would turn every note
        #   save into a read-modify-write.
        # com.sun:auto-snapshot=true: notes are edited continuously and an
        #   accidental deletion is invisible until much later.
        gardens = {
          type = "zfs_fs";
          mountpoint = "/srv/gardens";
          options = {
            mountpoint = "legacy";
            exec = "off";
            setuid = "off";
            devices = "off";
            atime = "off";
            acltype = "posix";
            "com.sun:auto-snapshot" = "true";
          };
        };

        # /srv/audiobooks — M14.  Audiobookshelf's library, the ebook halves
        #   Storyteller consumes, and the synced EPUB3s it produces.
        #
        # A SEPARATE DATASET, AND NOT A SUBDIRECTORY OF /srv/media.  The
        # distinction matters and it is the opposite of invariant #2's
        # instruction, so it needs its own justification:
        #
        #   Invariant #2 says never to create a sub-dataset UNDER /srv/media,
        #   because a dataset boundary inside the hardlink domain silently
        #   turns every *arr import into a copy.  This is a SIBLING of
        #   /srv/media, not a child of it, so it creates no boundary inside
        #   that domain and cannot cause that failure.
        #
        #   Nothing here is ever hardlinked from anywhere.  Audiobookshelf has
        #   no importer — it scans a directory a human fills — and Storyteller
        #   READS a pair and WRITES a new file rather than linking either.  So
        #   there is no chain to break, which is exactly why docs/history.md
        #   says Audiobookshelf is the one M14 service that does not owe the
        #   hardlink proof.
        #
        # recordsize=1M: audiobooks are large and read sequentially, the same
        #   pattern as /srv/media.  ZFS uses variable block sizes up to the
        #   recordsize, so the EPUB halves are not padded out to 1M.
        # exec/setuid/devices=off: library data, never executable — the
        #   /srv/media reasoning, and it applies with more force here because
        #   Storyteller is the one M14 service running as an opaque container
        #   image (see machines/ernst/containers/storyteller.nix).
        # com.sun:auto-snapshot=true: this is NOT re-acquirable in the way
        #   /srv/media is.  A synced EPUB3 costs an hour of forced alignment to
        #   regenerate, and the DRM-free source pairs are a manual acquisition
        #   rather than something an *arr can fetch again.
        #
        # CREATED BY HAND ONCE, like every other dataset in this block — see
        # the note at the top of `datasets` and docs/guides/ernst-zdata-datasets.md.
        # disko does not create datasets on an existing pool; it only emits the
        # fileSystems entry that mounts them.
        audiobooks = {
          type = "zfs_fs";
          mountpoint = "/srv/audiobooks";
          options = {
            mountpoint = "legacy";
            recordsize = "1M";
            exec = "off";
            setuid = "off";
            devices = "off";
            atime = "off";
            "com.sun:auto-snapshot" = "true";
          };
        };

        # /srv/photos — M22.  Immich's media location: the ORIGINALS it owns,
        #   plus the thumbnails, previews and encoded videos it derives from
        #   them.  See machines/ernst/containers/immich.nix.
        #
        # A SIBLING OF /srv/media, NOT A CHILD — the audiobooks argument,
        # repeated because it is the one mistake invariant #2 is written to
        # prevent.  A sub-dataset under /srv/media would put a dataset boundary
        # inside the hardlink domain and silently turn every *arr import into a
        # copy.  Nothing here is hardlinked from anywhere: Immich ingests by
        # COPYING an upload into its own storage-template path and then owns
        # that file outright, so there is no chain to break.
        #
        # AND NOT A SUBDIRECTORY OF /srv/state EITHER, which is the other place
        # this could plausibly have gone.  /srv/state holds service databases
        # and config — small, random-write, 128K recordsize, snapshotted for
        # config churn.  This is 150–200 GB of large sequential-read originals
        # with a completely different access pattern and a completely different
        # snapshot argument.  Immich's DATABASE does live on /srv/state; its
        # LIBRARY lives here.  Keeping them apart is what lets each carry the
        # properties it actually wants.
        #
        # recordsize=1M: dominated by JPEGs of several MB, DNGs of 25–40 MB and
        #   video.  ZFS uses variable block sizes up to the recordsize, so the
        #   small generated thumbnails are not padded out to 1M.  SET AT
        #   CREATION — it only applies to new writes and cannot be fixed
        #   retroactively for data already on the dataset.
        # exec/setuid/devices=off: user photographs, never executable.  The
        #   /srv/media reasoning, and it applies with force here because this
        #   dataset accepts uploads from two phones over the internet.
        # com.sun:auto-snapshot=true, and this is the least negotiable one in
        #   this file.  /srv/media and /srv/games opt out as re-acquirable;
        #   these are the family's photographs.  Once the retired Arch server
        #   is wiped, the copy here and the copy in /srv/unsorted are all there
        #   is — and the import in containers/immich.nix is what makes the
        #   second one redundant, so the snapshots are what is left.
        #
        #   IT ALSO COVERS A DELETE PATH THE OTHER DATASETS DO NOT HAVE.  Every
        #   other library on this pool is written by a service and read by
        #   people.  This one is DELETED FROM BY PEOPLE, from a phone, with a
        #   swipe — and Immich's trash is a database flag with a retention
        #   period, not a filesystem-level undo.  A snapshot is the only thing
        #   that survives "emptied the trash" on a device in someone's pocket.
        #
        # CREATED BY HAND ONCE, like every other dataset in this block — see
        # docs/guides/ernst-zdata-datasets.md.  disko does not create datasets
        # on an existing pool; it only emits the fileSystems entry that mounts
        # them.  M14 shipped a dataset without adding that runbook section and
        # put this machine in emergency; do not repeat it.
        photos = {
          type = "zfs_fs";
          mountpoint = "/srv/photos";
          options = {
            mountpoint = "legacy";
            recordsize = "1M";
            exec = "off";
            setuid = "off";
            devices = "off";
            atime = "off";
            "com.sun:auto-snapshot" = "true";
          };
        };

        # zdata/nextcloud — the household file store (M23).
        #
        # recordsize=1M, and the argument is NOT "it is a library so copy
        # photos".  recordsize is a MAXIMUM, not a quantum: the small files in
        # config/ and store-apps/ still occupy what they occupy.  What 1M buys
        # is that a 4 GB upload is not 32,768 records of metadata, and the
        # access pattern that would make it the wrong answer — in-place partial
        # rewrites of large files — is not one Nextcloud has.  It writes user
        # files WHOLE, over WebDAV PUT.  The database, which does do partial
        # rewrites and wants 128K, is deliberately NOT on this dataset; it is on
        # zdata/state, exactly as Immich's is.
        #
        # exec/setuid/devices=off: household documents, never executable, and
        # this dataset accepts uploads from the internet.
        #
        # com.sun:auto-snapshot=true, and it is as non-negotiable here as it is
        # on zdata/photos, for a reason this dataset shares with that one and
        # with nothing else on the pool: IT IS DELETED FROM BY PEOPLE.  Sync is
        # not backup — a file deleted on a laptop is deleted here moments later,
        # and Nextcloud's trash is a database flag with a retention period, not
        # a filesystem-level undo.  A snapshot is what survives an emptied trash.
        #
        # NO acltype=posix, unlike /srv/unsorted and /srv/gardens.  Those two
        # carry POSIX ACLs because the source tree arrived with them from the
        # old box's Nextcloud/Samba setup.  THIS Nextcloud keeps its sharing
        # model in its own database and writes plain 0700 nextcloud:nextcloud —
        # enabling acltype here would add a property nothing reads.
        #
        # CREATED BY HAND ONCE, like every other dataset in this block — see
        # docs/guides/ernst-zdata-datasets.md.  disko does not create datasets
        # on an existing pool; it only emits the fileSystems entry that mounts
        # them.  M14 shipped a dataset without adding that runbook section and
        # put this machine in emergency; do not repeat it.
        nextcloud = {
          type = "zfs_fs";
          mountpoint = "/srv/nextcloud";
          options = {
            mountpoint = "legacy";
            recordsize = "1M";
            exec = "off";
            setuid = "off";
            devices = "off";
            atime = "off";
            "com.sun:auto-snapshot" = "true";
          };
        };

        # zdata/docs — the household document archive (M32).
        #
        # recordsize=1M, on zdata/nextcloud's argument rather than a new one: a
        # scanned PDF is written WHOLE and is never partially rewritten in
        # place, which is the access pattern that would make 1M wrong.
        # recordsize is a MAXIMUM and not a quantum, so the thumbnails cost
        # what they occupy.  The index, the scikit-learn classifier model and
        # PostgreSQL all DO partial rewrites, want 128K, and are deliberately
        # not here — they are on zdata/state, exactly as Immich's and
        # Nextcloud's databases are.
        #
        # exec/setuid/devices=off: scanned paper, never executable, and this
        # dataset accepts uploads from the internet.
        #
        # com.sun:auto-snapshot=true, and this is the THIRD dataset on the pool
        # where it is non-negotiable rather than nice — after zdata/photos and
        # zdata/nextcloud, and for a sharper version of their reason.  Those
        # two are deleted from by people.  So is this one, from a phone, with a
        # swipe — and paperless's trash is a database flag with a retention
        # period, not a filesystem undo.  What makes it sharper is that the
        # SOURCE IS GONE: the point of scanning a document is to throw the
        # paper away, so unlike a photograph on a phone or a file on a laptop
        # there is no second copy anywhere to re-acquire it from.
        #
        # NO acltype=posix, for nextcloud's reason: paperless keeps its
        # permission model in its own database and writes plain
        # 0700 paperless:paperless.  The ONE directory with a non-trivial mode
        # is /srv/docs/inbox at 2770 paperless:docsin, and a setgid bit is not
        # an ACL.
        #
        # CREATED BY HAND ONCE, like every other dataset in this block — see
        # docs/guides/ernst-zdata-datasets.md.  disko does not create datasets
        # on an existing pool; it only emits the fileSystems entry that mounts
        # them.  M14 shipped a dataset without adding that runbook section and
        # put this machine in emergency; do not repeat it.
        docs = {
          type = "zfs_fs";
          mountpoint = "/srv/docs";
          options = {
            mountpoint = "legacy";
            recordsize = "1M";
            exec = "off";
            setuid = "off";
            devices = "off";
            atime = "off";
            "com.sun:auto-snapshot" = "true";
          };
        };

        # zdata/darktable — lgo's darktable raw archive: ARWs and their XMP
        # sidecars (the edits), one directory per film roll. Synced to the
        # laptops' ~/Pictures/Darktable by Syncthing. NOT Immich's: Immich
        # gets the finished exports, from darktable's Immich export target
        # (modules/users/lgo/darktable.nix).
        #
        # recordsize=1M: 25–40 MB raws, written once; the XMPs are rewritten
        #   WHOLE, never in place, so 1M costs them nothing. Set at creation.
        # com.sun:auto-snapshot=true is the backup here. Syncthing replicates
        #   a deletion on a laptop to this copy, and for these raws there is
        #   no other copy to re-acquire from.
        # No acltype=posix: Syncthing writes plain modes and owns the tree.
        #
        # CREATED BY HAND ONCE — docs/guides/ernst-zdata-datasets.md.
        darktable = {
          type = "zfs_fs";
          mountpoint = "/srv/darktable";
          options = {
            mountpoint = "legacy";
            recordsize = "1M";
            exec = "off";
            setuid = "off";
            devices = "off";
            atime = "off";
            "com.sun:auto-snapshot" = "true";
          };
        };

        # zdata/backup — reserved.  Not created here; when the backup strategy
        # is chosen we may want a very different recordsize / compression /
        # (perhaps) encryption story, so add it deliberately at that point.
      };
    };
  };

  ##############################################################################
  # `nofail` on /srv/audiobooks — added after this dataset TOOK ERNST DOWN.
  #
  # ── WHAT HAPPENED, 2026-08-28 ─────────────────────────────────────────────
  #
  #   M14 added zdata/audiobooks.  disko does not create datasets on an existing
  #   pool — it only emits the `fileSystems` entry that mounts them — so the
  #   dataset is created by hand from docs/guides/ernst-zdata-datasets.md.
  #   Every command in that runbook passes `-o mountpoint=legacy`, and M14 did
  #   not add a section for this dataset, so there was nothing concrete to copy.
  #
  #   A ZFS dataset whose `mountpoint` property is NOT `legacy` cannot be
  #   mounted by mount(8) at all — zfs refuses outright.  So `srv-audiobooks.mount`
  #   failed, and because a `fileSystems` entry is `RequiredBy` local-fs.target
  #   by default, local-fs.target failed with it and the machine went to
  #   emergency: no sshd, no containers, no microvm, no exporters.  The kernel
  #   still answered ping and still sent RST on :22, which is what made it look
  #   like a crash rather than a failed mount.
  #
  #   THE POINT IS NOT THE MISSING PROPERTY.  That was one mistake and it is
  #   fixed in the runbook.  The point is that A LIBRARY DATASET WAS ALLOWED TO
  #   BE A HARD BOOT DEPENDENCY OF THE WHOLE NAS.  /srv/audiobooks holds
  #   audiobooks.  Nothing about ernst booting, serving Jellyfin, running the
  #   VPN guest or accepting SSH depends on it, and the blast radius of any
  #   failure here — a typo'd property, a pool that imports late, a dataset
  #   nobody created yet — should be "Audiobookshelf is down", not "the server
  #   is unreachable and needs a console".
  #
  # ── WHY THIS IS NOT APPLIED TO THE OTHER /srv DATASETS ───────────────────
  #
  #   Deliberately narrow.  /srv/media and /srv/state are different: services
  #   that write there without them mounted would scribble onto zroot, which
  #   ROLLS BACK (invariant #7), so silent success is worse than loud failure
  #   for those two.  The same objection applies here in miniature and is
  #   answered by the check unit in containers/storyteller.nix rather than by
  #   taking the host down — see `audiobooks-dataset-check.service`, which fails
  #   loudly and stops the two consumers while leaving everything else running.
  #
  #   `fileSystems.<n>.options` is a list and disko's own definition is
  #   `[ "defaults" ]`, so this MERGES with it rather than replacing it — no
  #   mkForce, and `defaults,nofail` is what reaches the mount unit.
  ##############################################################################
  fileSystems."/srv/audiobooks".options = ["nofail"];

  ##############################################################################
  # `nofail` on /srv/photos — M22, and the same argument, applied deliberately
  # rather than by symmetry.
  #
  # The section above says this is "deliberately narrow" and names /srv/media
  # and /srv/state as the two that must NOT have it, because a service writing
  # to an unmounted /srv/state scribbles onto zroot and loses it at the next
  # boot.  That objection applies here in full: Immich writing to an unmounted
  # /srv/photos would put the family's photo library on a filesystem that rolls
  # back.
  #
  # It gets `nofail` anyway, and the objection is answered the same way M14
  # answered it — by moving the loud failure OUT of local-fs.target and INTO a
  # unit that only stops the one service:
  #
  #   `nofail` here   -> a missing or mis-propertied zdata/photos costs
  #                      Immich, not sshd, not Jellyfin, not the VPN guest.
  #   `immich-dirs`   -> in containers/immich.nix, and unlike its audiobooks
  #                      counterpart it is `requires` + `requiredBy` on
  #                      container@immich rather than mere ordering.  An
  #                      Immich that starts without its media location is not
  #                      a degraded Immich showing an empty library — it is a
  #                      NEW, EMPTY library that will happily accept a phone's
  #                      entire camera roll onto zroot and lose it on the next
  #                      reboot, while the mobile app reports success.
  #
  # That is the Storyteller distinction from containers/storyteller.nix, not
  # the Audiobookshelf one, and it is why this dataset's consumer is blocked by
  # its check while the arr container's is not.
  ##############################################################################
  fileSystems."/srv/photos".options = ["nofail"];

  ##############################################################################
  # `nofail` on /srv/nextcloud — M23, third and last application of the same
  # argument, and it is the strongest case of the three.
  #
  # Both preconditions from the /srv/photos section hold here.  The objection
  # holds: Nextcloud writing to an unmounted /srv/nextcloud would put the
  # household's documents, calendars and contacts on a filesystem that rolls
  # back, while every sync client reported success.  And the answer holds:
  # `nextcloud-dirs` in containers/nextcloud.nix is `requires` + `requiredBy` on
  # container@nextcloud, so that failure costs Nextcloud and nothing else.
  #
  # WHAT MAKES IT THE STRONGEST CASE is the direction of the damage.  An Immich
  # that comes up empty is a library that stops showing photographs; the phones
  # keep their originals.  A Nextcloud that comes up empty is a SYNC SOURCE that
  # claims every file was deleted, and the clients on miralda, jens and biene
  # will faithfully propagate that — sync is not backup, and it is not
  # one-directional.  Keeping this dataset out of local-fs.target's hard
  # dependency chain is therefore not only about protecting sshd; it is about
  # making sure the service that could do that damage cannot start at all
  # unless its storage is the storage it thinks it is.
  ##############################################################################
  fileSystems."/srv/nextcloud".options = ["nofail"];

  ##############################################################################
  # `nofail` on /srv/docs — M32, fourth application, and the shortest argument
  # of the four because the three above have already made it.
  #
  # Both preconditions hold: the consumer is one container, and
  # `paperless-dirs` in containers/paperless.nix is `requires` + `requiredBy`
  # on container@paperless, so an unmounted dataset costs paperless and nothing
  # else rather than taking local-fs.target and sshd down with it.
  #
  # The damage it prevents is Immich's shape, not Nextcloud's — there is no
  # sync client here to propagate a deletion — but with the one twist
  # zdata/docs's own comment makes: the phones report every upload as a success
  # and the paper original has already been recycled.  A document archive that
  # silently writes to zroot is the only service on this machine that can
  # destroy something which exists nowhere else.
  ##############################################################################
  fileSystems."/srv/docs".options = ["nofail"];

  # `nofail` on /srv/darktable, on the same terms: its one consumer, Syncthing,
  # is what must not start on an unmounted tree — and Syncthing already refuses
  # a folder whose `.stfolder` marker is missing, so an empty mountpoint stops
  # the folder instead of being synced to the laptops as a mass deletion.
  fileSystems."/srv/darktable".options = ["nofail"];
}
