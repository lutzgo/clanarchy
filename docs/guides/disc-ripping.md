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
| `disc-rip audiobook start "Author" "Title"` | Opus 64 kbit/s per track, every CD until `finish` | `/srv/audiobooks/library/Author/Title/` | Audiobookshelf |
| … `--kinder` | same | `/srv/audiobooks/kinder/Author/Title/` | Audiobookshelf (Kinder) |
| `disc-rip movie next "Title (Year)"` | main feature, lossless MKV | `/srv/media/library/movies/Title (Year)/Title (Year).mkv` | Jellyfin, Radarr |
| `disc-rip video next-all <name>` | every title ≥ 5 min | `/srv/media/ingest/disc/video/<name>/` | — (TV series, extras: by hand) |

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
disc-rip audiobook finish
```

- **While a session is open, every CD is the next disc of that book**, music
  CD or not. Close it with `finish` or `abort` before ripping music.
- Track titles come from MusicBrainz when the disc is there; album, author and
  disc number are always overwritten with what you typed.
- **MP3 audiobook CDs** (data discs) are copied as they are, not re-encoded.
  *Unverified: no MP3 CD had been through it when this was written.*
- `finish` flattens the discs into `CD01 - 01 - Title.opus` … and keeps the
  first disc's cover as `cover.jpg`. It then moves the book into the library
  in one rename, so Audiobookshelf never sees half a book.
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

The same file also gets an `sdf_Stop` line, which `disc-rip` re-adds before
every MakeMKV run. Without it, MakeMKV 2.0.0 on Linux hangs forever at
"SDF auto" (its drive-capability probe). That was measured here on
2026-12-03, and it's a known MakeMKV bug. The value is this drive's own SDF
id (`MAKEMKV_SDF_STOP` in `disc-rip.nix`), so **a different drive needs its
own id**: run MakeMKV once and copy the `SDF auto v0a6: …` line from its debug
output.

### Not supported

- **UHD (4K) Blu-ray**, until the drive is flashed. See below. A 4K disc is
  detected, nothing is ripped, the disc is ejected, and the notification says
  "Disc needs LibreDrive".
- **TV series** go through `video next-all`, and are then named and moved into
  `/srv/media/library/tvshows/` by hand (Sonarr's `Show/Season 01/` layout).

## 4K / UHD Blu-ray: needs a firmware flash

Measured on 2026-12-03 with a UHD disc in the drive:

- The drive is an LG BU40N on the **MT1959** chipset, firmware **1.05**. That
  chipset can do LibreDrive; MT1939 drives can't, at any firmware.
- MakeMKV on stock firmware says: *"LibreDrive compatible drive is required
  to open this disc - video can't be decrypted."* The same run also said
  *"current AACS host certificate is revoked by your drive"*, so some newer
  **regular** Blu-rays may fail for the same reason.

So 4K needs the drive cross-flashed to a LibreDrive firmware. The MakeMKV
forum recommends `1.03-MK` for the BU40N (some people go down to `1.00`).
This is a manual, one-time, at-your-own-risk step: a failed flash can brick
the drive. It isn't automated here:

1. Get the firmware and the flashing instructions from the MakeMKV forum's
   LibreDrive / BU40N threads.
2. Flash with no disc in the drive. On Linux, flashing with MakeMKV newer
   than 1.17.7 is reported to hang, so most people flash from Windows or use
   an older `makemkv-bin`.
3. **Never install LG's official firmware update afterwards.** It turns
   LibreDrive off again.

Afterwards, MakeMKV's drive line reports a different firmware. That changes
the SDF id, so `MAKEMKV_SDF_STOP` in `disc-rip.nix` must be updated (see "The
MakeMKV key" above).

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
