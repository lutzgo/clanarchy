# Mediathek downloads

ARD, ZDF, 3sat, arte and ORF programmes reach the TV library in two ways.

| Route | For | How |
|---|---|---|
| **MediathekArr** (automatic) | most programmes, including *Universum* and *Wildes Deutschland* | Sonarr searches, MediathekArr downloads, Sonarr imports. Nothing to do |
| **`mediathek-get`** (by hand) | what MediathekArr gets wrong or misses | you pick from a list, the tool downloads and imports into Sonarr |

## What MediathekArr does, and where it goes wrong

MediathekArr answers Sonarr's **episode** searches (series + season +
episode). It finds the Mediathek items by the series' German name from its
metadata server, and without a community ruleset it uses best-effort
matching, labelled `MATCH.UNCERTAIN` in the release name. It labels each
release with **its own** episode number, and Sonarr imports by that number.

That breaks where MediathekArr's numbering and Sonarr's disagree. Measured
2026-12-03:

| Series | Agreement | Consequence |
|---|---|---|
| *Universe (1987)* / Universum | 633 of 634 dated episodes, all 158 since 2020 | automatic works; Sonarr grabbed eight new episodes on its own that day |
| *Wild Germany* / Wildes Deutschland | all airdates agree, but **S01E01–E05 have rotated titles** ("Der Spreewald" is MediathekArr's E01, Sonarr's E05) | one misfile happened: Sonarr's S01E01 "Nordfriesland" holds *Der Spreewald* |

So **Wild Germany S01E01–E05 are unmonitored in Sonarr**. Unmonitored
episodes are never searched or grabbed automatically. Get those five with
`mediathek-get`, which imports under Sonarr's numbering. Everything else in
the series stays automatic.

**Check a new German series the same way** before relying on automatic
grabs: compare a few of Sonarr's episode titles with the release names
MediathekArr returns for the same SxxEyy.

A plain title search (`/api?t=tvsearch&q=…`, or `tvdbid` without season and
episode) returns only ruleset matches, so 0 hits there do **not** mean
MediathekArr cannot find a series. (That mistake was made here once, and the
first version of this guide was built on it.)

## `mediathek-get`

Runs on ernst, as root:

```bash
mediathek-get list "Wild Germany" "wildes deutschland"   # series in Sonarr, Mediathek topic
mediathek-get list 175 universum --missing               # Sonarr id works too; only what is missing
mediathek-get get 2 5 7          # download rows 2, 5, 7 as their suggested episodes
mediathek-get get 4=S03E02       # row 4, as an episode you name
DRY=1 mediathek-get get 2        # show what would happen
```

- **The series must already be in Sonarr.** The first argument is its Sonarr
  title (part of it) or id. The second is the **Mediathek topic**, the German
  programme name as the broadcaster uses it. Sonarr's title is often English.
- `list` shows each Mediathek item with a **suggested episode** and whether it
  is already in the library. The suggestion compares titles and needs at least
  0.75 similarity; multi-part episodes must agree on the part number. Rows
  without a confident match say so; give those an episode yourself (`n=SxxEyy`).
- Only items whose topic matches exactly are listed ("Universum" does not
  list "Universum History", a different ORF series). Audio-description and
  sign-language versions are skipped.
- `get` downloads the broadcaster's HD file (usually 1080p), tags the audio
  German, and imports it into Sonarr as that episode. Sonarr renames it and
  replaces an existing file. Nothing is imported that `list` did not show you.
- Where the German titles come from: Sonarr's episode titles, or, where Sonarr
  only has "TBA" (most of *Universum*), MediathekArr's metadata, used only
  when season, episode and airdate all agree.

### Wish list: fetch an episode once it appears

```bash
mediathek-get want "Wild Germany" "wildes deutschland" S01E01   # one or more SxxEyy
mediathek-get wants                                             # what is on the list
mediathek-get unwant 1                                          # n from `wants`
```

A timer in the arr container runs `mediathek-get watch` daily at 07:45. It
fetches a wanted episode as soon as a Mediathek item matches it and takes it
off the list. Because nobody watches it, it is stricter than `get`: only a
match at score 0.9 or more, for exactly the wanted episode. A weaker match is
only logged, for you to `list` and `get` by hand. An episode that has reached
the library some other way drops off the list. Log:
`journalctl -M arr -u mediathek-get-watch`.

The list lives in `/var/lib/mediathek-get/wants.json` inside the container,
on the persisted container root.

Mediathek items expire, usually after weeks to months. What `list` shows
today may be gone next month.

**Wildes Österreich:** Sonarr's *Wild Austria* (TVDB 364902) is the 2018
two-parter *Wildes Österreich – Die Kraft des Wassers*. On 2026-12-03 the
Mediathek had nothing under that name.

### Where it lives

`machines/ernst/mediathek-get.py`, run inside `container@arr`
(`machines/ernst/containers/arr/mediathek-get.nix`), because that is where
Sonarr's API key is staged. The host command of the same name is a wrapper.
Downloads pass through `/srv/media/torrents/mediathek/manual/`, MediathekArr's
own tree on the library's dataset.

## Rulesets

A community ruleset (mediathekarr.pcjones.de, login required, accounts come
from the maintainer) turns `MATCH.UNCERTAIN` into a defined mapping. It does
**not** fix a numbering conflict like Wild Germany's season 1, because the
numbers still come from MediathekArr's metadata. The series names it needs
are already there: MediathekArr's metadata has *Wildes Deutschland*,
*Universum* and *Wildes Österreich – Die Kraft des Wassers*.
