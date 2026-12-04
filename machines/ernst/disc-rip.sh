# machines/ernst/disc-rip.sh
#
# Body of `disc-rip`.  NOT standalone: disc-rip.nix prepends the path
# constants (STATE, INGEST, MUSIC_STAGING, MOVIES, ABS_ROOT, ABS_STAGE,
# CD_OFFSET, NTFY_SPLIT, NTFY_URL_FILE, NTFY_TOKEN_FILE, MAKEMKV_MINLEN) and
# wraps this in writeShellApplication.  See docs/guides/disc-ripping.md.
#
# One entry point for both the udev-started unit (`disc-rip auto sr0`) and the
# operator's commands.  Every queue is a file under $STATE, so the unit and
# the operator agree on what the next disc is for without talking to each
# other.
#
#   $STATE/audiobook     an open audiobook session; while it exists EVERY
#                        audio or data CD is the next disc of that book
#   $STATE/next-video    what the next DVD/BD is (movie "Title (Year)", or all)
#   $STATE/next-music    a MusicBrainz release id or "untagged" for the next CD
#   $STATE/paused        present: inserted discs are ignored
#   $STATE/history.log   one line per finished job
#
# The tray is ejected at the end of EVERY job, success or not, so a disc that
# stays in the drive is one nothing has touched — and a stray udev "change"
# event (a deploy, `udevadm trigger`) cannot re-rip a finished disc.

export HOME="$STATE"   # makemkvcon keeps its key and caches in ~/.MakeMKV
DEV=/dev/sr0

die() { echo "disc-rip: $*" >&2; exit 1; }
log() { echo "disc-rip: $*"; }
now() { date '+%F %T'; }
record() { printf '%s\t%s\n' "$(now)" "$*" >> "$STATE/history.log"; }

# ntfy, through the same var and URL splitter as the ZFS zedlet, so a rip lands
# on the topic every other ernst alert uses.  Never fatal: a notification that
# fails must not fail the rip it reports.
notify() {
  local title=$1 msg=$2 tags=${3:-cd} split base topic
  [ -r "$NTFY_URL_FILE" ] || { log "(no ntfy var) $title: $msg"; return 0; }
  split=$("$NTFY_SPLIT" "$NTFY_URL_FILE" 2>/dev/null) || { log "(ntfy url unusable) $title: $msg"; return 0; }
  base=${split% *}
  topic=${split#* }
  local auth=()
  if [ -n "$NTFY_TOKEN_FILE" ] && [ -r "$NTFY_TOKEN_FILE" ]; then
    auth=(-H "Authorization: Bearer $(tr -d '[:space:]' < "$NTFY_TOKEN_FILE")")
  fi
  # Retried: one publish died with curl (35) "Connection reset by peer"
  # (2026-12-03), and that was the message saying the rip had failed.
  curl -fsS -m 15 --retry 3 --retry-all-errors --retry-delay 5 "${auth[@]}" -H "Title: $title" -H "Tags: $tags" \
    --data-binary "$msg" "$base/$topic" > /dev/null || log "ntfy publish failed"
}

usage() {
  cat <<'EOF'
disc-rip — rip a disc on ernst into the right library

Inserting a disc starts `disc-rip@sr0` on its own.  What it does depends on
the queue below; with nothing queued:
  audio CD  → FLAC, MusicBrainz-tagged → music library (Navidrome)
  DVD / BD  → main feature, lossless MKV → /srv/media/ingest/disc/video/

Audiobooks (Audiobookshelf):
  disc-rip audiobook start "Author" "Title" [--kinder] [--manual]
                               every CD inserted now is the next disc of it;
                               finishes by itself after the last disc
                               MusicBrainz knows of (--manual: never)
  disc-rip audiobook finish    move the book into the library
  disc-rip audiobook abort     forget the session (keeps ripped files)

Movies (Jellyfin / Radarr):
  disc-rip movie next "Title (Year)"     the next DVD/BD goes straight in
  disc-rip movie file <ingest-dir> "Title (Year)"
                                         file a disc ripped without a name
Series (Jellyfin / Sonarr) — while a session is open, EVERY DVD/BD is
the next disc of it:
  disc-rip series start "Show (Year)" [--season N] [--episode N] [--min M]
                               episodes → tvshows/Show (Year)/Season NN/
                               Show (Year) - SNNENN.mkv  (titles ≥ M min, 15)
  disc-rip series episode|season|min <n>   correct the session
  disc-rip series finish                   close it

  disc-rip video next-all <name>         next DVD/BD: every title ≥ 5 min
                                         into ingest (TV series, extras)

Music:
  disc-rip music next <mbid>             use this MusicBrainz release
  disc-rip music next untagged           rip without MusicBrainz, to ingest

Other:
  disc-rip status | log | rip | pause | resume | clear
  disc-rip makemkv-key <key>             store the MakeMKV (beta) key
  DRY=1 disc-rip auto sr0                print what would happen
EOF
}

# ── helpers ─────────────────────────────────────────────────────────────────

# Names become directory names; a "/" in an artist or title must not.
safe() { printf '%s' "$1" | tr '/' '-' | sed 's/^[. ]*//; s/[ .]*$//'; }

valid_movie_name() {
  [[ $1 =~ ^.+\ \([12][0-9]{3}\)$ ]] || die "'$1' is not 'Title (Year)' — the shape Radarr and Jellyfin both match on"
}

# key=value file → shell variables, without sourcing it (values hold spaces,
# quotes and the odd `$`).
kv() { sed -n "s/^$2=//p" "$1" | head -n1; }

# A FRESH probe of the drive, never udev's database.  The database is what
# the last probe saw, and an eject-request event keeps it unchanged: measured
# 2026-12-03, `udevadm info` still listed an 18-track audio CD while a Blu-ray
# was in the drive.
media_props() { "$CDROM_ID" "$DEV" 2>/dev/null || true; }
prop() { media_props | sed -n "s/^$1=//p" | head -n1; }
has_media() { media_props | grep -q '^ID_CDROM_MEDIA=1'; }
# The label from udev's database, NOT blkid on the disc: blkid's UDF probe
# reads near the end of the disc, which on a UHD disc times out after 30 s and
# RESETS the drive — and a reset drops LibreDrive mode under a running
# MakeMKV (measured 2026-12-03, dmesg: Read(10) timeout, "device reset").
# The label is cosmetic; staleness here costs a directory name, nothing more.
disc_label() { udevadm info -q property -n "$DEV" 2>/dev/null | sed -n 's/^ID_FS_LABEL=//p' | head -n1; }

dirs() {
  install -d -m 2770 -g media "$INGEST" "$INGEST/music" "$INGEST/video" "$ABS_STAGE"
  install -d -m 0750 -g media "$STATE" "$STATE/logs"
}

# cyanrip's log and cue are provenance, not library content.  Timestamped,
# because two discs of one album write logs of the same name.
stash_logs() {
  local f
  while IFS= read -r -d '' f; do mv "$f" "$STATE/logs/$(date +%Y%m%d-%H%M%S)-$(basename "$f")"; done \
    < <(find "$1" \( -name '*.log' -o -name '*.cue' \) -print0)
}

# The eject races udev: closing the drive after a rip makes udev probe it, and
# while that probe holds the device the kernel answers the eject with EBUSY.
# That race is how the first rip on ernst looped (2026-12-03): the disc stayed
# in, the probe saw media, and the same CD was ripped again.  So: settle,
# retry, and CHECK — and if the disc will not leave, say so and mark it held.
eject_disc() {
  local i
  for i in 1 2 3 4 5; do
    udevadm settle --timeout=10 || true
    eject "$DEV" 2>&1 || true
    sleep 2
    has_media || { rm -f "$STATE/held"; return 0; }
    log "eject attempt $i: the disc is still in"
  done
  touch "$STATE/held"
  notify "Disc not ejected" "Take it out by hand — it will not be ripped again while it stays in." warning
  return 1
}

# MakeMKV rewrites settings.conf itself, so our lines are re-asserted before
# every use.  An EMPTY value removes the key: sdf_Stop is only for a drive
# WITHOUT LibreDrive firmware (it stops the "SDF auto" hang of MakeMKV 2.0.0,
# forum t=42148), and on a LibreDrive drive it switches LibreDrive OFF —
# measured on ernst 2026-12-03 after the 1.03 flash: with it, "LibreDrive
# compatible drive is required"; without it, "Using LibreDrive mode".
# app_DefaultSelectionString is which tracks a remux keeps — see
# MAKEMKV_SELECTION in disc-rip.nix.
mkv_setting() {   # mkv_setting <conf> <key> <value>
  if [ -z "$3" ]; then sed -i "/^$2 /d" "$1"; return 0; fi
  grep -qF "$2 = \"$3\"" "$1" && return 0
  sed -i "/^$2 /d" "$1"
  printf '%s = "%s"\n' "$2" "$3" >> "$1"
}
makemkv_settings() {
  local conf=$STATE/.MakeMKV/settings.conf
  install -d -m 0700 "$STATE/.MakeMKV"
  touch "$conf"
  mkv_setting "$conf" sdf_Stop "$MAKEMKV_SDF_STOP"
  mkv_setting "$conf" app_DefaultSelectionString "$MAKEMKV_SELECTION"
}

# MusicBrainz allows one request a second and answers a burst with 503 —
# measured: `-I` followed at once by the rip's own lookup failed that way.  So
# a pause after the probe, and up to three attempts, emptying the output dir
# in between.  run_cyanrip <dir> <args…>
run_cyanrip() {
  local dir=$1 i; shift
  for i in 1 2 3; do
    sleep 2
    (cd "$dir" && cyanrip "$@") && return 0
    log "cyanrip attempt $i failed"
    find "$dir" -mindepth 1 -delete
    sleep 15
  done
  return 1
}

# ── audio CD → music ────────────────────────────────────────────────────────

rip_music() {
  local discid release="" untagged=0 info out
  info=$(cyanrip -d "$DEV" -s "$CD_OFFSET" -I 2>&1 || true)
  discid=$(sed -n 's/^DiscID: *//p' <<< "$info" | head -n1)
  [ -n "$discid" ] || die "could not read a DiscID — is it an audio CD?"
  if [ -f "$STATE/next-music" ]; then
    release=$(cat "$STATE/next-music")
    [ "$release" = untagged ] && { untagged=1; release=""; }
  fi

  if [ "$untagged" = 0 ] && [ -z "$release" ] && ! grep -q '^Found MusicBrainz release' <<< "$info"; then
    local url
    url=$(grep -A1 '^MusicBrainz URL' <<< "$info" | tail -n1 | tr -d '[:space:]')
    notify "CD not on MusicBrainz" "Disc $discid has no MusicBrainz release. Add it ($url) and re-insert, or: disc-rip music next <mbid> / disc-rip music next untagged" warning
    record "music  no-match  $discid"
    return 0
  fi

  if [ "${DRY:-0}" = 1 ]; then log "DRY: would rip $discid (release ${release:-auto}, untagged=$untagged)"; return 0; fi

  # Ripped into ingest first, NOT into the staging tree: music-import runs at
  # 06:00 and would publish half an album if it caught a rip in progress.
  out=$(mktemp -d "$INGEST/music/.rip-XXXXXX")
  local args=(-d "$DEV" -s "$CD_OFFSET" -o flac -L "{album}" -M "{album}")
  if [ "$untagged" = 1 ]; then
    args+=(-N -D "$discid")
  else
    args+=(-D "{album_artist}/{album}{if #date# > #0# (|date|)}")
    [ -n "$release" ] && args+=(-R "$release")
  fi
  notify "Ripping CD" "$(sed -n 's/^Album: *//p' <<< "$info" | head -n1) — $discid" cd
  run_cyanrip "$out" "${args[@]}" || { rm -rf "$out"; die "cyanrip failed on $discid"; }
  rm -f "$STATE/next-music"

  stash_logs "$out"

  if [ "$untagged" = 1 ]; then
    mv "$out/$discid" "$INGEST/music/$discid"
    rmdir "$out"
    notify "CD ripped (untagged)" "$INGEST/music/$discid — tag it by hand, then move it under /srv/media/staging/music/<Artist>/<Album>/" cd
    record "music  untagged  $INGEST/music/$discid"
    return 0
  fi

  # Into beets' staging tree, which music-publish copies into the library
  # (ledger, case-insensitive artist merge, :media modes).  A second disc of
  # the same album merges into the same folder.
  local artist album
  while IFS= read -r -d '' album; do
    artist=$(basename "$(dirname "$album")")
    install -d -m 2775 -g media "$MUSIC_STAGING/$artist"
    cp -rn --reflink=auto -T "$album" "$MUSIC_STAGING/$artist/$(basename "$album")"
    record "music  ok  $artist/$(basename "$album")"
    notify "CD ripped" "$artist — $(basename "$album") → Navidrome (publishing now)" cd,white_check_mark
  done < <(find "$out" -mindepth 2 -maxdepth 2 -type d -print0)
  rm -rf "$out"
  systemctl start --no-block music-import.service
}

# ── audio/data CD → the open audiobook session ──────────────────────────────

retag() {   # retag <file> <disc>  — album/author/disc from the session
  local f=$1 disc=$2 tmp
  tmp="${f%.*}.retag.${f##*.}"
  ffmpeg -nostdin -loglevel error -y -i "$f" -map 0 -map_metadata 0 -c copy \
    -metadata album="$AB_TITLE" -metadata album_artist="$AB_AUTHOR" \
    -metadata artist="$AB_AUTHOR" -metadata disc="$disc" "$tmp"
  mv -f "$tmp" "$f"
}

rip_audiobook() {
  local s=$STATE/audiobook n dir info audio
  AB_AUTHOR=$(kv "$s" author)
  AB_TITLE=$(kv "$s" title)
  dir=$(kv "$s" stage)
  n=$(( $(kv "$s" discs) + 1 ))
  local cdn
  cdn=$(printf 'CD%02d' "$n")
  audio=$(prop ID_CDROM_MEDIA_TRACK_COUNT_AUDIO)

  if [ "${DRY:-0}" = 1 ]; then log "DRY: would rip $cdn of '$AB_AUTHOR — $AB_TITLE' into $dir"; return 0; fi
  notify "Ripping audiobook $cdn" "$AB_AUTHOR — $AB_TITLE" books
  rm -rf "${dir:?}/$cdn"

  if [ "${audio:-0}" -gt 0 ]; then
    # MusicBrainz first, for the track titles; `-a` would switch the lookup off
    # (measured: every title became "Unknown track"), so the book's own
    # album/author are written afterwards by retag.
    info=$(cyanrip -d "$DEV" -s "$CD_OFFSET" -I 2>&1 || true)
    # FLAC, then Opus by ffmpeg: cyanrip 0.9.3.1's own Opus output fails on
    # the first frame with FFmpeg 8+ ("Error encoding: Invalid argument",
    # measured 2026-12-04 with -b 64, 96 and none), and cyanrip then
    # segfaults writing out the tracks it never opened.
    local args=(-d "$DEV" -s "$CD_OFFSET" -o flac -G -D "$cdn" -F "{track} - {title}" -L "$cdn" -M "$cdn")
    grep -q '^Found MusicBrainz release' <<< "$info" || args+=(-N -a "album=$AB_TITLE")
    install -d "$dir/.try"
    run_cyanrip "$dir/.try" "${args[@]}" || { rm -rf "$dir/.try"; die "cyanrip failed on $cdn"; }
    mv -T "$dir/.try/$cdn" "$dir/$cdn"; rm -rf "$dir/.try"
    stash_logs "$dir/$cdn"
    local fl
    for fl in "$dir/$cdn"/*.flac; do
      ffmpeg -nostdin -loglevel error -y -i "$fl" -map 0:a -map_metadata 0 \
        -c:a libopus -b:a 64k "${fl%.flac}.part.opus" || die "Opus encode failed: $fl"
      mv -f "${fl%.flac}.part.opus" "${fl%.flac}.opus"
      rm -f "$fl"
    done
  else
    # An MP3/data CD: the files are already encoded — copy, do not transcode.
    local mnt
    mnt=$(mktemp -d)
    mount -o ro "$DEV" "$mnt" || die "data disc did not mount"
    install -d "$dir/$cdn"
    find "$mnt" -type f \( -iname '*.mp3' -o -iname '*.m4a' -o -iname '*.m4b' -o -iname '*.ogg' -o -iname '*.opus' -o -iname '*.flac' \) -print0 \
      | sort -z | xargs -0 -r cp -t "$dir/$cdn"
    umount "$mnt"; rmdir "$mnt"
    [ -n "$(ls -A "$dir/$cdn")" ] || die "no audio files on the data disc"
  fi

  # MusicBrainz's place of this disc in its release ("disc 2 of 3"), read
  # before retag overwrites `disc` with the session's own count.
  local f mb_disc="" mb_total=""
  for f in "$dir/$cdn"/*; do
    case "$f" in *.jpg|*.png) continue ;; esac
    mb_disc=$(mb_tag "$f" disc); mb_total=$(mb_tag "$f" totaldiscs)
    break
  done
  for f in "$dir/$cdn"/*; do
    case "$f" in *.jpg|*.png) continue ;; esac
    retag "$f" "$n"
  done
  sed -i "s/^discs=.*/discs=$n/" "$s"
  record "audiobook  $cdn  $AB_AUTHOR — $AB_TITLE"

  # The last disc of the release, and at least as many discs in the session
  # as the release has: nothing is left to insert, so close the book.  Both
  # conditions, so a box ripped out of order does not close at its last disc.
  if [ "$(kv "$s" manual)" != 1 ] && [[ $mb_total =~ ^[0-9]+$ ]] && [[ $mb_disc =~ ^[0-9]+$ ]] \
     && [ "$mb_disc" -eq "$mb_total" ] && [ "$n" -ge "$mb_total" ]; then
    local dest
    dest=$(ab_finish)
    notify "Audiobook finished" "$AB_AUTHOR — $AB_TITLE: MusicBrainz lists $mb_total disc(s), all ripped. In Audiobookshelf after its next scan: $dest" books,white_check_mark
  else
    notify "Audiobook $cdn done" "$AB_AUTHOR — $AB_TITLE. Insert the next disc, or: disc-rip audiobook finish" books,white_check_mark
  fi
}

# One tag of an audio file, from either the container or the stream (Opus
# keeps cyanrip's tags on the stream); empty when absent.
mb_tag() {
  ffprobe -v error -show_entries "format_tags=$2:stream_tags=$2" -of default=nw=1:nk=1 "$1" 2>/dev/null \
    | sed -n 's#/.*##; /^[0-9][0-9]*$/{p;q}'
}

# Move the open session's book into its library, and close the session.
# Prints the destination.  Called by `audiobook finish` and by rip_audiobook
# after the last disc (from inside disc-rip@, hence no is-active check here).
ab_finish() {
  local s=$STATE/audiobook author title lib stage n dest
  author=$(kv "$s" author); title=$(kv "$s" title); lib=$(kv "$s" lib)
  stage=$(kv "$s" stage); n=$(kv "$s" discs)
  [ "$n" -gt 0 ] || die "no disc ripped yet"
  dest="$ABS_ROOT/$lib/$(safe "$author")/$(safe "$title")"
  [ -e "$dest" ] && die "$dest exists"
  # Flat: "CD01 - 01 - Title.opus".  Audiobookshelf orders by the disc and
  # track tags, the names make the order obvious to a person too.
  local d f cover=""
  for d in "$stage"/CD*; do
    for f in "$d"/*; do
      case "$f" in
        *.jpg|*.png) [ -z "$cover" ] && cover=$f ;;
        *) mv "$f" "$stage/$(basename "$d") - $(basename "$f")" ;;
      esac
    done
  done
  [ -n "$cover" ] && mv "$cover" "$stage/cover.${cover##*.}"
  find "$stage" -mindepth 1 -maxdepth 1 -type d -exec rm -rf {} +
  # The Cover Art Archive often has no cover for a Hörspiel, or a small one:
  # book-cover keeps a square one >= 600 px and otherwise finds the book on
  # iTunes.  Before the move, so Audiobookshelf's first scan sees it.
  book-cover "$stage" "$author" "$title" >&2 || true
  install -d -m 2770 -g media "$(dirname "$dest")"
  mv -T "$stage" "$dest"   # same dataset (zdata/audiobooks): a rename
  chgrp -R media "$dest"; find "$dest" -type f -exec chmod 0660 {} +
  rm -f "$s"
  record "audiobook  finished  $dest ($n discs)"
  printf '%s\n' "$dest"
}

audiobook_cmd() {
  local s=$STATE/audiobook
  case "${1:-}" in
    start)
      shift
      [ $# -ge 2 ] || die 'usage: disc-rip audiobook start "Author" "Title" [--kinder] [--manual]'
      [ -f "$s" ] && die "a session is open ($(kv "$s" author) — $(kv "$s" title)); finish or abort it first"
      local author=$1 title=$2 lib=library manual=0 opt
      shift 2
      for opt in "$@"; do
        case "$opt" in
          --kinder) lib=kinder ;;
          --manual) manual=1 ;;
          *) die "unknown option '$opt' (expected --kinder, --manual)" ;;
        esac
      done
      local stage
      stage="$ABS_STAGE/$(safe "$author") - $(safe "$title")"
      [ -e "$ABS_ROOT/$lib/$(safe "$author")/$(safe "$title")" ] && die "already in the $lib library"
      dirs
      install -d -m 2770 -g media "$stage"
      printf 'author=%s\ntitle=%s\nlib=%s\nstage=%s\ndiscs=0\nmanual=%s\n' "$author" "$title" "$lib" "$stage" "$manual" > "$s"
      if [ "$manual" = 1 ]; then
        echo "Session open: $author — $title → $lib.  Insert CD 1; close it with: disc-rip audiobook finish"
      else
        echo "Session open: $author — $title → $lib.  Insert CD 1.  It finishes by itself after the last disc MusicBrainz knows of; otherwise: disc-rip audiobook finish"
      fi
      ;;
    finish)
      [ -f "$s" ] || die "no audiobook session open"
      systemctl is-active -q disc-rip@sr0.service && die "a disc is still being ripped"
      local n dest
      n=$(kv "$s" discs)
      dest=$(ab_finish)
      echo "$dest — $n disc(s).  Audiobookshelf picks it up on its next scan."
      ;;
    abort)
      [ -f "$s" ] || die "no audiobook session open"
      echo "Session closed.  Ripped discs stay in $(kv "$s" stage)."
      rm -f "$s"
      ;;
    *) die 'usage: disc-rip audiobook start|finish|abort' ;;
  esac
}

# ── DVD / Blu-ray ───────────────────────────────────────────────────────────

# TINFO:<title>,9,0,"h:mm:ss" is the duration, ,11,0,"<bytes>" the size.  The
# main feature is the longest title, the larger one on a tie (seamless-
# branching discs list the same film more than once).
longest_title() {
  awk -F'[:,]' '
    /^TINFO:[0-9]+,9,0,/ { split($0, a, "\""); split(a[2], t, ":"); d[$2] = t[1]*3600 + t[2]*60 + t[3] }
    /^TINFO:[0-9]+,11,0,/ { split($0, a, "\""); s[$2] = a[2] + 0 }
    END { best = -1; for (i in d) if (d[i] > bd || (d[i] == bd && s[i] > bs)) { best = i; bd = d[i]; bs = s[i] }; print best }
  '
}

# mkv_scan <minlen-seconds> <label> — sets $info to makemkvcon's robot-mode
# title list.  Returns 1 (already recorded and notified) when the disc needs
# LibreDrive; dies when the scan fails.
mkv_scan() {
  local minlen=$1 label=$2
  # Bounded: on a disc it cannot use, makemkvcon holds /dev/sg* and polls
  # forever instead of failing (measured with an audio CD, 2026-12-03).
  # The LibreDrive verdict is checked BEFORE the exit status: on a UHD disc
  # makemkvcon prints it and then keeps retrying the key exchange past any
  # sane timeout (measured: still running after 300 s).
  # A second try on the LibreDrive verdict: the drive HAS LibreDrive firmware,
  # yet the FIRST scan after the drive sat idle returned the verdict three
  # times on 2026-12-03, and an immediate second scan engaged LibreDrive every
  # time.  A genuinely unsupported disc says the same thing twice.
  local inforc try
  for try in 1 2; do
    inforc=0
    info=$(timeout 600 makemkvcon -r --cache=1 --minlength="$minlen" info "dev:$DEV" 2>&1) || inforc=$?
    grep -q 'LibreDrive compatible drive is required' <<< "$info" || break
    [ "$try" = 1 ] && { log "LibreDrive verdict on the first scan — retrying once"; sleep 30; }
  done
  if grep -q 'LibreDrive compatible drive is required' <<< "$info"; then
    record "video  needs-libredrive  $label"
    notify "Disc needs LibreDrive" "$label is a disc this drive's stock firmware cannot decrypt (4K/UHD). See docs/guides/disc-ripping.md, 4K." warning
    return 1
  fi
  if [ "$inforc" != 0 ]; then
    notify "Disc unreadable" "makemkvcon info failed (rc=$inforc) on $label — see journalctl -u disc-rip@sr0" warning
    die "makemkvcon info failed"
  fi
  if grep -q 'registration key\|evaluation period' <<< "$info"; then
    notify "MakeMKV key" "MakeMKV wants a key: disc-rip makemkv-key <key> (forum.makemkv.com, beta key thread)" warning
  fi
  # The volume label as MakeMKV read it off the disc (CINFO:32).  This, not
  # udev's ID_FS_LABEL, is what identifies a disc: udev's probe of a UHD disc
  # can come back without a label (measured 2026-12-03 — the series map then
  # saw "disc" and would have re-filed disc 1 as new episodes).
  disc_volume=$(sed -n 's/^CINFO:32,0,"\(.*\)"$/\1/p' <<< "$info" | head -n1)

}

rip_video() {
  local mode="" name="" label out idx minlen=$MAKEMKV_MINLEN
  label=$(disc_label); label=${label:-disc}
  makemkv_settings
  if [ -f "$STATE/next-video" ]; then
    mode=$(kv "$STATE/next-video" mode); name=$(kv "$STATE/next-video" name)
  fi
  [ "$mode" = all ] && minlen=300

  mkv_scan "$minlen" "$label" || return 0
  label=${disc_volume:-$label}

  if [ "${DRY:-0}" = 1 ]; then log "DRY: $label mode=${mode:-ingest} name=$name title=$(longest_title <<< "$info")"; return 0; fi

  out=$(mktemp -d "$INGEST/video/.rip-XXXXXX")
  if [ "$mode" = all ]; then
    notify "Ripping all titles" "$label → $name" dvd
    makemkvcon -r --minlength="$minlen" mkv "dev:$DEV" all "$out" > "$STATE/logs/$label.makemkv.log" 2>&1 \
      || { rm -rf "$out"; die "makemkvcon failed — $STATE/logs/$label.makemkv.log"; }
    rm -f "$STATE/next-video"
    mv -T "$out" "$INGEST/video/$(safe "$name")"
    record "video  all  $INGEST/video/$(safe "$name")"
    notify "Disc ripped" "$label: all titles → $INGEST/video/$(safe "$name")" dvd,white_check_mark
    return 0
  fi

  idx=$(longest_title <<< "$info")
  [ "$idx" -ge 0 ] || { rm -rf "$out"; die "no title ≥ $minlen s on $label"; }
  notify "Ripping ${name:-$label}" "title $idx, lossless remux" dvd
  makemkvcon -r --minlength="$minlen" mkv "dev:$DEV" "$idx" "$out" > "$STATE/logs/$label.makemkv.log" 2>&1 \
    || { rm -rf "$out"; die "makemkvcon failed — $STATE/logs/$label.makemkv.log"; }
  local mkv
  mkv=$(find "$out" -name '*.mkv' -printf '%s %p\n' | sort -n | tail -n1 | cut -d' ' -f2-)
  [ -n "$mkv" ] || { rm -rf "$out"; die "makemkvcon wrote no mkv"; }

  if [ "$mode" = movie ]; then
    rm -f "$STATE/next-video"
    file_movie "$mkv" "$name"
    rm -rf "$out"
  else
    local dest
    dest="$INGEST/video/$(safe "$label")-$(date +%Y%m%d-%H%M)"
    mv -T "$out" "$dest"
    record "video  ingest  $dest"
    notify "Disc ripped — needs a name" "$dest. File it: disc-rip movie file $(basename "$dest") \"Title (Year)\"" dvd
  fi
}

# ── DVD / Blu-ray → the open series session ──────────────────────────────────

# The episodes on a scanned disc, one "<title> <seconds> <source>" line each,
# in SEGMENT order — by the number of the first .m2ts a title plays — NOT in
# MakeMKV's title order, which is the playlist order.  Measured 2026-12-03 on
# Planet Erde II UHD disc 1: playlists 00149/00166/00167 play segments
# 60/58/59, and frames from the rips showed 58 = Islands (E01), 60 = Jungles
# (E03), i.e. the segments were in broadcast order and the playlists were
# not.  Still a heuristic — the notification lists the mapping.  TINFO attribute 26
# is a title's segment map: two playlists with the SAME map are one episode
# twice (keep the first), and a playlist whose map contains the maps of two or
# more others is a "play all" (drop it).  Short extras are already gone:
# the scan ran with the session's minimum length.
series_titles() {
  awk -F'"' '
    function idx(f,   k) { split(f, k, /[:,]/); if (k[2] + 0 > max) max = k[2] + 0; return k[2] + 0 }
    /^TINFO:[0-9]+,9,0,/  { i = idx($1); split($2, t, ":"); d[i] = t[1]*3600 + t[2]*60 + t[3] }
    /^TINFO:[0-9]+,16,0,/ { src[idx($1)] = $2 }
    /^TINFO:[0-9]+,26,0,/ { seg[idx($1)] = $2 }
    END {
      for (i = 0; i <= max; i++) if (i in d) {
        if (seg[i] in owner) drop[i] = 1; else owner[seg[i]] = i
      }
      for (i = 0; i <= max; i++) if ((i in d) && !drop[i] && index(seg[i], ",")) {
        n = split(seg[i], a, ","); split("", set); for (x = 1; x <= n; x++) set[a[x]] = 1
        inside = 0
        for (j = 0; j <= max; j++) if ((j in d) && j != i && !drop[j]) {
          m = split(seg[j], b, ","); all = 1
          for (y = 1; y <= m; y++) if (!(b[y] in set)) { all = 0; break }
          if (all) inside++
        }
        if (inside >= 2) drop[i] = 1
      }
      for (i = 0; i <= max; i++) if ((i in d) && !drop[i]) { split(seg[i], f, ","); print f[1] + 0, i, d[i], src[i] }
    }' | sort -n -k1,1 -k2,2 | cut -d' ' -f2-
}

# The session remembers, per disc, which title became which episode:
#   map=<disc label>|<title>|<season>|<episode>
# written BEFORE the first rip of that disc.  A re-inserted disc reuses its
# map and rips only the episodes whose files are missing — so a title that
# failed (measured 2026-12-03: E03 died at 18 of 19 GB after a drive reset)
# is retried under its own number instead of shifting the whole disc.
rip_series() {
  local s=$STATE/series label show season next min dir known
  show=$(kv "$s" show); season=$(kv "$s" season); next=$(kv "$s" next); min=$(kv "$s" min)
  label=$(disc_label); label=${label:-disc}
  makemkv_settings
  mkv_scan $(( min * 60 )) "$label" || return 0
  label=${disc_volume:-$label}

  local titles
  titles=$(series_titles <<< "$info")
  [ -n "$titles" ] || { notify "No episodes found" "$label: no title of $min min or more. Lower it: disc-rip series min <minutes>" warning; return 0; }
  [ -n "$disc_volume" ] || die "MakeMKV reported no volume label, so this disc cannot be told apart from the others — not ripping it into the series"
  known=$(grep -F "map=$label|" "$s" || true)

  # Plan first, rip second: every target is decided and checked BEFORE
  # anything is ripped.
  local plan="" e=$next idx secs src m sn en name todo=() newmaps=()
  while read -r idx secs src; do
    if [ -n "$known" ]; then
      m=$(grep -F "map=$label|$idx|" <<< "$known" | head -n1 || true)
      [ -n "$m" ] || { log "title $idx is not in this disc's map — skipped"; continue; }
      IFS='|' read -r _ _ sn en <<< "$m"
    else
      sn=$season; en=$e; e=$((e + 1))
      newmaps+=("map=$label|$idx|$sn|$en")
    fi
    name="$TVSHOWS/$(safe "$show")/$(printf 'Season %02d' "$sn")/$(safe "$show") - $(printf 'S%02dE%02d' "$sn" "$en").mkv"
    if [ -e "$name" ]; then
      [ -n "$known" ] || die "$name exists — fix the episode number: disc-rip series episode <n>"
      plan+="$(printf 'S%02dE%02d' "$sn" "$en") ← title $idx: already in the library"$'\n'
      continue
    fi
    todo+=("$idx|$sn|$en|$src")
    plan+="$(printf 'S%02dE%02d' "$sn" "$en") ← title $idx ($src, $((secs / 60)) min)"$'\n'
  done <<< "$titles"

  if [ "${DRY:-0}" = 1 ]; then log "DRY: $label${known:+ (known disc)}"; printf '%s' "$plan"; return 0; fi
  if [ "${#todo[@]}" -eq 0 ]; then
    notify "$show: nothing to do" "$label: every episode of this disc is already in the library." dvd
    return 0
  fi
  if [ -z "$known" ]; then
    printf '%s\n' "${newmaps[@]}" >> "$s"
    sed -i "s/^next=.*/next=$e/; s/^discs=.*/discs=$(( $(kv "$s" discs) + 1 ))/" "$s"
  fi
  notify "Ripping $show" "$label:"$'\n'"$plan" dvd

  local t out mkv
  for t in "${todo[@]}"; do
    IFS='|' read -r idx sn en src <<< "$t"
    dir="$TVSHOWS/$(safe "$show")/$(printf 'Season %02d' "$sn")"
    name="$(safe "$show") - $(printf 'S%02dE%02d' "$sn" "$en").mkv"
    install -d -m 2770 -g media "$TVSHOWS/$(safe "$show")" "$dir"
    out=$(mktemp -d "$INGEST/video/.rip-XXXXXX")
    makemkvcon -r --minlength=$(( min * 60 )) mkv "dev:$DEV" "$idx" "$out" > "$STATE/logs/$label-t$idx.makemkv.log" 2>&1 \
      || { rm -rf "$out"; die "makemkvcon failed on title $idx — re-insert the disc to retry it"; }
    mkv=$(find "$out" -name '*.mkv' -printf '%s %p\n' | sort -n | tail -n1 | cut -d' ' -f2-)
    [ -n "$mkv" ] || { rm -rf "$out"; die "makemkvcon wrote no mkv for title $idx ($STATE/logs/$label-t$idx.makemkv.log) — re-insert the disc to retry it"; }
    mv -n "$mkv" "$dir/$name"   # ingest and tvshows share zdata/media: a rename
    # `mv -n` refuses an existing target SILENTLY, and the rm below would then
    # throw the fresh rip away.  Stop with the rip left where it is.
    [ ! -e "$mkv" ] || die "$dir/$name appeared during the rip — not overwritten; the rip is kept at $mkv"
    chgrp media "$dir/$name"; chmod 0660 "$dir/$name"
    rm -rf "$out"
    record "series  $dir/$name  ← title $idx ($src)"
  done
  notify "$show: disc done" "$label:"$'\n'"$plan""Next new disc starts at E$(printf '%02d' "$(kv "$s" next)"), or: disc-rip series finish" dvd,white_check_mark
}

series_cmd() {
  local s=$STATE/series
  case "${1:-}" in
    start)
      shift
      [ $# -ge 1 ] || die 'usage: disc-rip series start "Show (Year)" [--season N] [--episode N] [--min MINUTES]'
      [ -f "$s" ] && die "a series session is open ($(kv "$s" show)); finish it first"
      local show=$1 season=1 ep=1 min=15; shift
      while [ $# -gt 0 ]; do
        case "$1" in
          --season) season=$2; shift 2 ;;
          --episode) ep=$2; shift 2 ;;
          --min) min=$2; shift 2 ;;
          *) die "unknown option $1" ;;
        esac
      done
      [[ $season =~ ^[0-9]+$ && $ep =~ ^[0-9]+$ && $min =~ ^[0-9]+$ ]] || die "season, episode and min are numbers"
      dirs
      printf 'show=%s\nseason=%s\nnext=%s\nmin=%s\ndiscs=0\n' "$show" "$season" "$ep" "$min" > "$s"
      echo "Series session: $show, season $season, from episode $ep (titles ≥ $min min)."
      echo "→ $TVSHOWS/$(safe "$show")/$(printf 'Season %02d' "$season")/.  Insert disc 1."
      ;;
    episode|season|min)
      [ -f "$s" ] || die "no series session open"
      [[ ${2:-} =~ ^[0-9]+$ ]] || die "usage: disc-rip series $1 <number>"
      local key=$1; [ "$key" = episode ] && key=next
      sed -i "s/^$key=.*/$key=$2/" "$s"
      echo "$1 set to $2" ;;
    finish)
      [ -f "$s" ] || die "no series session open"
      systemctl is-active -q disc-rip@sr0.service && die "a disc is still being ripped"
      echo "Closed: $(kv "$s" show), $(kv "$s" discs) disc(s), next would have been E$(kv "$s" next)."
      record "series  finished  $(kv "$s" show) ($(kv "$s" discs) discs)"
      rm -f "$s" ;;
    *) die 'usage: disc-rip series start|episode|season|min|finish' ;;
  esac
}

# file_movie <mkv> "Title (Year)" — into Radarr's and Jellyfin's layout.
file_movie() {
  local mkv=$1 name=$2 dir
  valid_movie_name "$name"
  dir="$MOVIES/$(safe "$name")"
  [ -e "$dir/$(safe "$name").mkv" ] && die "$dir/$(safe "$name").mkv exists — not overwriting"
  install -d -m 2770 -g media "$dir"
  mv -n "$mkv" "$dir/$(safe "$name").mkv"   # ingest and movies share zdata/media
  [ ! -e "$mkv" ] || die "$dir/$(safe "$name").mkv appeared meanwhile — not overwritten; the rip is kept at $mkv"
  chgrp media "$dir/$(safe "$name").mkv"; chmod 0660 "$dir/$(safe "$name").mkv"
  record "movie  ok  $dir"
  notify "Movie filed" "$name → Jellyfin" dvd,white_check_mark
  echo "$dir"
}

# ── dispatch for an inserted disc ───────────────────────────────────────────

auto() {
  DEV=/dev/${1:-sr0}
  [ -f "$STATE/paused" ] && { log "paused — ignoring the disc"; return 0; }
  dirs
  modprobe sg 2>/dev/null || true   # MakeMKV talks to the drive through /dev/sg*

  # udev starts this on EVERY change event of the drive, removal included:
  # an empty drive is how a held disc is released.
  local p
  p=$(media_props)
  if ! grep -q '^ID_CDROM_MEDIA=1' <<< "$p"; then
    rm -f "$STATE/held"; log "no medium in $DEV"; return 0
  fi
  if [ -f "$STATE/held" ]; then
    log "the last disc could not be ejected and is still in — not ripping it again"
    return 0
  fi

  # Each rip runs in a subshell with errexit ON, and NOT in an `||` list —
  # bash disables errexit inside a tested subshell, which would let a failed
  # mv carry on.  So `die` and any failing command end the rip, and the eject
  # and the failure notice below still run.
  local rc job=none audio
  audio=$(sed -n 's/^ID_CDROM_MEDIA_TRACK_COUNT_AUDIO=//p' <<< "$p")
  if grep -qE '^ID_CDROM_MEDIA_(BD|DVD)' <<< "$p"; then
    if [ -f "$STATE/series" ]; then job=rip_series; else job=rip_video; fi
  elif [ -f "$STATE/audiobook" ]; then job=rip_audiobook
  elif [ "${audio:-0}" -gt 0 ]; then job=rip_music
  fi
  if [ "$job" = none ]; then
    notify "Data CD ignored" "No audiobook session is open, so a data CD has nowhere to go." warning
    rc=0
  else
    set +e; ( set -e; "$job" ); rc=$?; set -e
  fi

  [ "${DRY:-0}" = 1 ] || eject_disc || true
  if [ "$rc" != 0 ]; then
    record "FAILED  rc=$rc  see journalctl -u disc-rip@${DEV#/dev/}"
    notify "Rip failed" "journalctl -u disc-rip@${DEV#/dev/} — the disc was ejected" warning
  fi
  return "$rc"
}

# ── commands ────────────────────────────────────────────────────────────────

cmd=${1:-help}; shift || true
case "$cmd" in help|-h|--help) usage; exit 0 ;; esac
[ "$(id -u)" = 0 ] || die "run as root (ssh root@ernst)"
case "$cmd" in
  auto) auto "$@" ;;
  audiobook) audiobook_cmd "$@" ;;
  series) series_cmd "$@" ;;
  movie)
    case "${1:-}" in
      next) [ $# -eq 2 ] || die 'usage: disc-rip movie next "Title (Year)"'
            valid_movie_name "$2"; dirs
            printf 'mode=movie\nname=%s\n' "$2" > "$STATE/next-video"
            echo "Next DVD/BD → $MOVIES/$(safe "$2")/" ;;
      file) [ $# -eq 3 ] || die 'usage: disc-rip movie file <ingest-dir> "Title (Year)"'
            src="$INGEST/video/$2"
            [ -d "$src" ] || die "no $src"
            mkv=$(find "$src" -name '*.mkv' -printf '%s %p\n' | sort -n | tail -n1 | cut -d' ' -f2-)
            [ -n "$mkv" ] || die "no mkv in $src"
            file_movie "$mkv" "$3"
            rm -rf "${src:?}" ;;
      *) die 'usage: disc-rip movie next|file …' ;;
    esac ;;
  video)
    if [ "${1:-}" != next-all ] || [ $# -ne 2 ]; then die 'usage: disc-rip video next-all <name>'; fi
    dirs; printf 'mode=all\nname=%s\n' "$2" > "$STATE/next-video"
    echo "Next DVD/BD → every title ≥ 5 min into $INGEST/video/$(safe "$2")/" ;;
  music)
    if [ "${1:-}" != next ] || [ $# -ne 2 ]; then die 'usage: disc-rip music next <mbid>|untagged'; fi
    dirs; printf '%s\n' "$2" > "$STATE/next-music"
    echo "Next audio CD → ${2}" ;;
  status)
    if has_media; then echo "drive:     disc in ($(disc_label))"; else echo "drive:     empty"; fi
    [ -f "$STATE/held" ] && echo "HELD:      the last disc would not eject; it is ignored until it is taken out"
    echo "job:       $(systemctl is-active disc-rip@sr0.service || true)"
    [ -f "$STATE/paused" ] && echo "PAUSED:    inserted discs are ignored (disc-rip resume)"
    if [ -f "$STATE/audiobook" ]; then
      echo "audiobook: $(kv "$STATE/audiobook" author) — $(kv "$STATE/audiobook" title) ($(kv "$STATE/audiobook" lib)), $(kv "$STATE/audiobook" discs) disc(s) so far"
    fi
    if [ -f "$STATE/series" ]; then
      echo "series:    $(kv "$STATE/series" show) S$(printf %02d "$(kv "$STATE/series" season)") from E$(printf %02d "$(kv "$STATE/series" next)"), titles ≥ $(kv "$STATE/series" min) min, $(kv "$STATE/series" discs) disc(s) so far"
    fi
    [ -f "$STATE/next-video" ] && echo "next video: $(kv "$STATE/next-video" mode) $(kv "$STATE/next-video" name)"
    [ -f "$STATE/next-music" ] && echo "next CD:   $(cat "$STATE/next-music")"
    echo "recent:"; tail -n 5 "$STATE/history.log" 2>/dev/null | sed 's/^/  /' || true ;;
  log) exec journalctl -fu disc-rip@sr0.service ;;
  rip) exec systemctl start --no-block disc-rip@sr0.service ;;
  pause) dirs; touch "$STATE/paused"; echo "paused" ;;
  resume) rm -f "$STATE/paused"; echo "resumed" ;;
  clear) rm -f "$STATE/next-video" "$STATE/next-music"; echo "video/music queue cleared (audiobook session untouched)" ;;
  makemkv-key)
    [ $# -eq 1 ] || die "usage: disc-rip makemkv-key <key>"
    dirs; makemkv_settings
    conf=$STATE/.MakeMKV/settings.conf
    sed -i '/^app_Key/d' "$conf"
    printf 'app_Key = "%s"\n' "$1" >> "$conf"
    echo "stored in $conf" ;;
  help|-h|--help) usage ;;
  *) usage; exit 1 ;;
esac
