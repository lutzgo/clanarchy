# machines/ernst/disc-rip.nix — rip CDs, audiobook CDs, DVDs and Blu-rays into
# the libraries.  Usage: docs/guides/disc-ripping.md.
#
# THE DRIVE.  A Verbatim USB BD-RW (an LG BU40N inside, 18a5:0427) on the hub
# in socket 1-4, so /dev/sr0.  Its AccurateRip read offset is +6 — MEASURED
# 2026-12-03 with `cyanrip -f`, confirmed on 9 tracks of one disc.
#
# THE SHAPE.  Closing the tray on a disc fires a udev "change" event; the rule
# below starts disc-rip@sr0, which reads the queue in /srv/state/disc-rip and
# picks one of four paths:
#
#   audio CD, no session   cyanrip → FLAC → /srv/media/staging/music → music-import → Navidrome
#   CD, audiobook session  cyanrip → Opus 64k (or copied MP3s) → /srv/audiobooks/{library,kinder}
#   DVD/BD, named          makemkvcon → main feature → /srv/media/library/movies/T (Y)/T (Y).mkv
#   DVD/BD, unnamed        makemkvcon → main feature → /srv/media/ingest/disc/video/, named later
#
# WHY cyanrip AND NOT abcde/whipper: one binary does the secure rip, the
# MusicBrainz lookup, AccurateRip verification, cover art and tagging.
#
# WHY MUSIC GOES THROUGH THE STAGING TREE and not straight into the library:
# music-publish (containers/arr/music.nix) is the library's only writer — it
# keeps the ledger Lidarr's renames need and merges artist folders
# case-insensitively.  NOT through `music-stage`: that wrapper bakes in `-s`
# (singletons), right for playlists and wrong for an album.  cyanrip's
# MusicBrainz tags are already what beets would write.
#
# WHY A LOSSLESS REMUX: 34 TB free, and Radarr's profile is Remux already
# (containers/arr/video.nix).  MakeMKV is unfree; see modules/roles/htpc.nix.
# Its key lives in /srv/state/disc-rip/.MakeMKV, NOT in a clan var: it is
# rotated upstream every few months, and a prompting generator blocks deploys.
{
  config,
  lib,
  pkgs,
  ...
}: let
  stateDir = "/srv/state/disc-rip";
  ingest = "/srv/media/ingest/disc"; # same dataset as movies/ and staging/: moves are renames
  absRoot = "/srv/audiobooks";
  absStage = "${absRoot}/.disc-rip"; # same dataset as the ABS libraries, outside both
  musicStaging = "/srv/media/staging/music"; # containers/arr/ids.nix paths.beetsStaging
  movies = "/srv/media/library/movies";
  tvshows = "/srv/media/library/tvshows";

  ntfy = config.clanarchy.zfs.ntfy;
  ntfyTokenFile =
    if ntfy.auth.enable
    then config.clan.core.vars.generators.zfs-ntfy-token.files."token".path
    else "";

  # Which tracks a remux keeps (MakeMKV's app_DefaultSelectionString): every
  # video stream, and English and German audio and subtitles, plus tracks
  # that carry no language at all.  `-sel:mvcvideo` drops the 3D layer.
  # MakeMKV's codes are ISO 639-2/T: "deu", not "ger" (read off a disc).
  makemkvSelection = "-sel:all,+sel:video,+sel:audio&(eng|deu|nolang),+sel:subtitle&(eng|deu|nolang),-sel:mvcvideo,=100:all";

  bookCover = import ./book-cover.nix {inherit pkgs;};

  discRip = pkgs.writeShellApplication {
    name = "disc-rip";
    runtimeInputs = with pkgs; [
      cyanrip
      makemkv
      ffmpeg
      util-linux # eject, mount
      coreutils
      findutils
      gnugrep
      gnused
      gawk
      curl
      kmod
      systemd
      bookCover
    ];
    text = ''
      STATE=${stateDir}
      INGEST=${ingest}
      MUSIC_STAGING=${musicStaging}
      MOVIES=${movies}
      TVSHOWS=${tvshows}
      ABS_ROOT=${absRoot}
      ABS_STAGE=${absStage}
      CD_OFFSET=6
      MAKEMKV_MINLEN=600
      # EMPTY since the LibreDrive flash (1.05 → 1.03, 2026-12-03): sdf_Stop
      # would switch LibreDrive off.  See makemkv_settings in disc-rip.sh.
      # A drive on stock firmware needs its SDF id here, as MakeMKV logs it
      # ("SDF auto v0a6: …"); the 1.05 one was
      # HL-DT-ST_BD-RE_BU40N_1.05_212404231347_MO8P6NC2922.
      MAKEMKV_SDF_STOP=
      MAKEMKV_SELECTION=${lib.escapeShellArg makemkvSelection}
      CDROM_ID=${pkgs.systemd}/lib/udev/cdrom_id
      NTFY_SPLIT=${ntfy.splitScript}
      NTFY_URL_FILE=${config.clan.core.vars.generators.zfs-ntfy.files."url".path}
      NTFY_TOKEN_FILE=${lib.escapeShellArg ntfyTokenFile}

      ${builtins.readFile ./disc-rip.sh}
    '';
  };
in {
  # book-cover too, for fixing a cover by hand:
  #   book-cover --sweep /srv/audiobooks/library [--apply]
  environment.systemPackages = [discRip bookCover];

  # MakeMKV reaches the drive through SCSI generic; without `sg` there is no
  # /dev/sg* at all (measured 2026-12-03).  Also modprobed by the unit, since a
  # deploy is not a boot.
  boot.kernelModules = ["sg"];

  # UDISKS_IGNORE: a disc here is for ripping.  The HTPC session automounted
  # one under /run/media/go (measured 2026-12-03), and a mounted disc cannot
  # be ejected from inside the rip unit — the job ended HELD.
  #
  # EVERY "change" of the drive, with no media test here: udev's ID_CDROM_MEDIA
  # can be stale (an eject-request event skips cdrom_id and keeps the old
  # value), so the script probes the drive itself and decides.  An empty drive
  # is also how a disc that would not eject is released.  Eject-button events
  # are left out: cdrom_id ejects on those.  RUN + systemctl rather than
  # SYSTEMD_WANTS, which systemd only acts on when the device unit appears.
  services.udev.extraRules = ''
    SUBSYSTEM=="block", KERNEL=="sr[0-9]*", ACTION=="change", ENV{DISK_EJECT_REQUEST}!="?*", RUN+="${pkgs.systemd}/bin/systemctl start --no-block disc-rip@%k.service"
    SUBSYSTEM=="block", KERNEL=="sr[0-9]*", ENV{UDISKS_IGNORE}="1"
  '';

  # NO NON-ROOT MOUNTS OF THE OPTICAL DRIVE.  UDISKS_IGNORE above is a hint,
  # and Kodi (the HTPC session, user go) mounts an inserted disc through
  # udisks regardless: measured 2026-12-03, /run/media/go/<label> with the
  # hint set.  A mounted disc is locked, so the job's eject failed with EBUSY
  # (HELD) and the drive's own button did nothing.  polkit refuses the mount
  # itself; ripping reads the drive as root through /dev/sg*, untouched.
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id.indexOf("org.freedesktop.udisks2.filesystem-mount") === 0 &&
          /^\/dev\/sr[0-9]+$/.test(action.lookup("device") || "")) {
        return polkit.Result.NO;
      }
    });
  '';

  # One instance per drive, so a second "change" during a rip is a no-op start
  # of an already-active unit, never a second rip.  Runs for an hour or more
  # on a Blu-ray: `disc-rip log` follows it.
  systemd.services."disc-rip@" = {
    description = "Rip the disc in /dev/%i into the libraries";
    # A deploy that changes the tool would otherwise RESTART a running rip:
    # measured 2026-12-03 15:54, switch-to-configuration killed a 4K episode
    # at 12.4 of 18.5 GB, started it over, and blocked the deploy until the
    # new run finished.  The next disc picks up the new tool anyway.
    restartIfChanged = false;
    after = ["srv-media.mount" "srv-audiobooks.mount" "srv-state.mount" "network-online.target"];
    wants = ["network-online.target"]; # MusicBrainz, AccurateRip, MakeMKV's key server
    serviceConfig = {
      Type = "oneshot";
      # `+`: outside the sandbox, so every ReadWritePaths entry exists before
      # the namespace is built (a missing one is 226/NAMESPACE).  Not
      # tmpfiles: a `d` rule can run before zdata is mounted — see yt-audio.nix.
      ExecStartPre = [
        "+${pkgs.coreutils}/bin/install -d -m 0750 -g media ${stateDir}"
        "+${pkgs.coreutils}/bin/install -d -m 2770 -g media ${ingest} ${absStage}"
        "+${pkgs.kmod}/bin/modprobe sg"
      ];
      ExecStart = "${lib.getExe discRip} auto %i";
      # Root with the media group, the yt-audio arrangement: every library is
      # 2770 root:media, and UMask 0007 gives the libraries' own modes.
      Group = "media";
      UMask = "0007";
      ProtectSystem = "strict";
      ReadWritePaths = [stateDir ingest absRoot musicStaging movies tvshows];
      PrivateTmp = true;
      NoNewPrivileges = true;
      Nice = 10;
      IOSchedulingClass = "idle";
    };
  };
}
