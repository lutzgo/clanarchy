# Ripping discs on ernst

The Verbatim BD-RW on ernst's USB hub is `/dev/sr0`. **Closing the tray on a
disc starts a rip.** What happens to the disc depends on what you queued
before it went in. With nothing queued:

| Disc | Becomes | Lands in | Served by |
|---|---|---|---|
| Audio CD | FLAC, MusicBrainz-tagged, AccurateRip-verified | `/srv/media/library/music/<Artist>/<Album (Year)>/` | Navidrome |
| DVD / Blu-ray | main feature, lossless MKV remux | `/srv/media/ingest/disc/video/<LABEL>-<date>/` (waits for a name) | — |

With a queue entry:

| Queued with | Next disc becomes | Lands in | Served by |
|---|---|---|---|
| `disc-rip audiobook start "Author" "Title"` | Opus 64 kbit/s per track, every CD until the last disc (or `finish`) | `/srv/audiobooks/library/Author/Title/` | Audiobookshelf |
| … `--kinder` | same | `/srv/audiobooks/kinder/Author/Title/` | Audiobookshelf (Kinder) |
| `disc-rip movie next "Title (Year)"` | main feature, lossless MKV | `/srv/media/library/movies/Title (Year)/Title (Year).mkv` | Jellyfin, Radarr |
| `disc-rip series start "Show (Year)"` | every episode, every DVD/BD until `finish` | `/srv/media/library/tvshows/Show (Year)/Season 01/Show (Year) - S01E01.mkv` … | Jellyfin, Sonarr |
| `disc-rip video next-all <name>` | every title ≥ 5 min | `/srv/media/ingest/disc/video/<name>/` | — (extras, odd discs: by hand) |

The tray **ejects at the end of every job**, success or failure. Every step
sends an ntfy message to the same topic as ernst's other alerts, so your phone
says when to swap discs.

All commands run as root on ernst:

```bash
ssh root@ernst.skynet.lan
disc-rip status        # queue, running job, last 5 results
disc-rip log           # follow the running rip
```

## Music CDs

Insert the disc. That is all.

The tags come from MusicBrainz, and the rip is checked against AccurateRip
(drive offset +6, measured). The album goes into beets' staging tree,
`/srv/media/staging/music`, and `music-import` is started, so it reaches the
library through `music-publish`, the library's only writer. See
[the music pipeline](music-pipeline.md). A two-CD album merges into one
folder.

**Not on MusicBrainz?** Nothing is ripped. The disc ejects, and the
notification carries the MusicBrainz link to add the release. Then either:

```bash
disc-rip music next <release-mbid>   # after adding it, or when several releases match
disc-rip music next untagged         # rip anyway, to /srv/media/ingest/disc/music/<discid>/
```

…and re-insert the disc. An untagged rip stays in ingest until you tag it and
move it under `/srv/media/staging/music/<Artist>/<Album>/`. The next
`music-import` (06:00, or `systemctl start music-import`) then publishes it.

## Audiobook CDs and Hörspiele

```bash
disc-rip audiobook start "Rufus Beck" "Harry Potter und der Stein der Weisen"
# insert CD 1 … wait for "Audiobook CD01 done" … insert CD 2 … and so on
# after the last CD: "Audiobook finished" — nothing more to type
```

- **It finishes by itself after the last disc** — when MusicBrainz knows the
  release, the CD just ripped is its last disc ("2 of 2"), and the session
  holds at least that many discs. A one-CD Hörspiel is therefore done as soon
  as it is ripped. Otherwise (no MusicBrainz match, an MP3 CD) the
  notification says "Insert the next disc, or: disc-rip audiobook finish",
  and `finish` is still how the book is closed.
- **`--manual`** on `start` switches that off, for a book MusicBrainz lists as
  several separate releases (each "1 of 1"): then only `finish` closes it.

- **While a session is open, every CD is the next disc of that book**, music
  CD or not. Close it with `finish` or `abort` before ripping music.
- Track titles come from MusicBrainz when the disc is there; album, author and
  disc number are always overwritten with what you typed.
- **MP3 audiobook CDs** (data discs) are copied as they are, not re-encoded.
  *Unverified: no MP3 CD had been through it when this was written.*
- `finish` flattens the discs into `CD01 - 01 - Title.opus` … and keeps the
  first disc's cover as `cover.jpg`. It then moves the book into the library
  in one rename, so Audiobookshelf never sees half a book.
- **Covers:** the Cover Art Archive often has none for a Hörspiel, or only a
  small one. `book-cover` (`machines/ernst/book-cover.py`) keeps a square
  cover of at least 600 px and otherwise takes the book's cover from the
  iTunes store, at 3000 px — only when the title *and* a word of the author
  match. To fix covers already in a library:
  `book-cover --sweep /srv/audiobooks/library` lists the books with none
  (no image beside the audio, none embedded), `--apply` fetches them.
- Ripped discs wait in `/srv/audiobooks/.disc-rip/`, outside both libraries.
  `abort` leaves them there.

## DVDs and Blu-rays

```bash
disc-rip movie next "Alien (1979)"   # then insert the disc
```

Or insert it first, and name it afterwards:

```bash
disc-rip status                      # shows the ingest dir in "recent"
disc-rip movie file ALIEN-20261203-2015 "Alien (1979)"
```

The name **must** be `Title (Year)`. That is the folder shape Jellyfin and
Radarr both match on, and the tool refuses anything else. It never overwrites
an existing file.

The main feature is the **longest** title, and on a tie the largest
(seamless-branching discs list the film more than once). If it picked the
wrong one, use `disc-rip video next-all <name>`, re-insert the disc, and
choose by hand.

Expect 25–40 GB and roughly an hour per Blu-ray. A DVD takes 4–8 GB and
15–20 minutes.

**Radarr is not told.** Jellyfin shows the film on its next scan. If you add
the film in Radarr later (Monitor: None), Radarr adopts the existing file
instead of downloading it.

## TV series

```bash
disc-rip series start "Planet Erde II (2016)"     # season 1, from episode 1
# insert disc 1 … "disc done" … insert disc 2 … and so on
disc-rip series finish
```

- **While a session is open, every DVD/BD is the next disc of it.** Episodes
  go straight into the library, one remux per episode:
  `tvshows/Planet Erde II (2016)/Season 01/Planet Erde II (2016) - S01E01.mkv`.
  Numbering carries on across discs.
- **Name it as TheTVDB does**, so Sonarr and Jellyfin match it. German
  titles work if TVDB lists them as aliases; the English title is the safe
  choice.
- Options on `start`: `--season N`, `--episode N` (first episode number, for
  a later disc or season), `--min M` (minimum episode length in minutes,
  default 15; lower it for cartoons). `disc-rip series episode|season|min <n>`
  corrects an open session.
- **What counts as an episode:** every title at least `--min` long. Not
  counted: a "play all" playlist (one whose segments are those of two or more
  others), and a second playlist with the same segments as an earlier one.
- **The order is the disc's playlist order.** That's right on most discs but
  not all. The "Ripping …" notification lists `S01E01 ← title 0 (00149.mpls,
  52 min)` and so on. Check it against the episode guide; if a disc is out of
  order, rename the files by hand.
- **A failed episode: re-insert the same disc.** On a disc's first insert,
  the session records which title became which episode (`map=` lines in
  `/srv/state/disc-rip/series`). A re-inserted disc reuses that map and rips
  only the episodes whose files are missing, under their original numbers.
- Nothing is overwritten. If a *new* disc would land on an existing file, it
  is refused before anything is ripped, with a hint to fix the number with
  `series episode`.
- **Don't unmount, eject or probe the disc while a rip runs.** On this drive
  that can reset it, LibreDrive mode drops, and the episode fails near the end
  (it happened on 2026-12-03). If a job ends HELD, take the disc out by hand.
- Preview without ripping: `DRY=1 disc-rip auto sr0` with the disc in.

### The MakeMKV key

MakeMKV is free while in beta, but it wants the current beta key, which is
posted on the MakeMKV forum and changes every few months. When a rip
notification says "MakeMKV wants a key":

```bash
disc-rip makemkv-key T-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
```

The key is stored in `/srv/state/disc-rip/.MakeMKV/settings.conf`, not in a
clan var, because a rotating value behind a prompting generator would block
every deploy.

`disc-rip` also keeps one line of its own in that file: **which tracks to
keep**. That's every video stream, plus English and German audio and
subtitles (and tracks with no language); the 3D layer is dropped. The rule is
`makemkvSelection` in `disc-rip.nix`. MakeMKV's language codes are `eng` and
`deu` (not `ger`). Verified on a 4K disc: a German-only rule produced an MKV
with no audio, and the real rule kept the English track.

`sdf_Stop`: on a drive **without** LibreDrive firmware, MakeMKV 2.0.0 hangs
forever at "SDF auto", and `sdf_Stop = "<the drive's SDF id>"` stops the hang.
On a LibreDrive drive the same setting **switches LibreDrive off**. Since the
flash it is unset (`MAKEMKV_SDF_STOP=` in `disc-rip.nix`), and `disc-rip`
removes it from the file.

### Not supported

- **4K discs need LibreDrive.** If one still gets the verdict "Disc needs
  LibreDrive" (after an automatic retry), the disc is ejected and nothing is
  ripped.
- **TV series** go through `video next-all`, and are then named and moved into
  `/srv/media/library/tvshows/` by hand (Sonarr's `Show/Season 01/` layout).

## 4K / UHD Blu-ray

**Works since 2026-12-03.** The drive (LG BU40N, MT1959) was cross-flashed
from stock 1.05 to the LibreDrive firmware **1.03**, and MakeMKV logs *"Using
LibreDrive mode"*. A 4K title rips as a lossless remux, HEVC Main10 with HDR
as on the disc. Expect 15–20 GB per hour of video.

**A series disc is not a movie.** `movie next` keeps only the longest title;
use [series mode](#tv-series) for a disc like Planet Erde II, which holds three
~52-minute episodes.

**Never install LG's official firmware updates on this drive.** They turn
LibreDrive off again.

### How the flash was done (for a re-flash or a second drive)

The flash ran on ernst itself, with no Windows. Everything lives in
`/srv/state/disc-rip/firmware/`:

| File | What |
|---|---|
| `mkv1176/` | MakeMKV **1.17.6** from `nixos-24.05`. 2.0.0's flash tool hangs. The source tarballs had to be fetched from `makemkv.com/download/old/` and added with `nix-store --add-fixed sha256` first; their hashes matched nixpkgs' pins |
| `sdf.bin` | from `http://www.makemkv.com/svq/sdf.bin` |
| `HL-DT-ST-BD-RE_BU40N-1.03-NM00000-211810241934.bin` | from the Verbatim 43888 pack (`github.com/nxyzo/Flashing-Verbatim-43888-BU40N-to-1.03MK`); sha256 `64900e8d…5d57` |
| `backup/dump_user_…_1.05_….tar` | the drive's user data (calibration). A full dump is blocked by the firmware |

`/root/flash-bu40n.sh [dry|enc|plain]` checks everything first (hash,
disc-rip paused, drive empty, current firmware 1.05), then runs
`makemkvcon f -d /dev/sr0 -f sdf.bin rawflash enc -i <image>`. `enc` worked on
the first attempt. Afterwards `makemkvcon f -l` reported
`HL-DT-ST_BD-RE_BU40N_1.03_211810241934_MO8P6NC2922`.

## Other commands

| Command | Does |
|---|---|
| `disc-rip pause` / `resume` | ignore inserted discs, e.g. to burn something |
| `disc-rip rip` | start a rip of the disc already in the drive, if auto-start did not fire |
| `disc-rip clear` | drop the queued movie/music entry (an audiobook session is left alone) |
| `DRY=1 disc-rip auto sr0` | print what the disc in the drive would become |

## Where things are

| Path | What |
|---|---|
| `machines/ernst/disc-rip.nix` | the tool, the `disc-rip@` unit, the udev rule |
| `machines/ernst/disc-rip.sh` | the tool's body |
| `/srv/state/disc-rip/history.log` | one line per job |
| `/srv/state/disc-rip/logs/` | cyanrip logs and cue sheets, MakeMKV logs |
| `/srv/media/ingest/disc/` | rips that wait for a name or for tags |

## A disc that will not eject

`disc-rip` retries the eject and then checks it. If the disc is still in, you
get "Disc not ejected", and `disc-rip status` shows **HELD**. Take the disc
out by hand: it won't be ripped again while it stays in, and the empty drive
releases the hold.

## When it does not start on insert

```bash
udevadm monitor -p -s block      # close the tray: expect a "change" with ID_CDROM_MEDIA=1
journalctl -u disc-rip@sr0 -n 50
```

`disc-rip rip` starts the job by hand either way.
