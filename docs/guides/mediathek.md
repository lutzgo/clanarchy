# Mediathek downloads

ARD, ZDF, 3sat, arte and ORF programmes reach the TV library in two ways.

| Route | For | How |
|---|---|---|
| **MediathekArr** (automatic) | programmes it can find on its own | Sonarr searches, MediathekArr downloads, Sonarr imports. Nothing to do |
| **`mediathek-get`** (by hand) | programmes it cannot find, e.g. *Wildes Deutschland*, *Universum* | you pick from a list, the tool downloads and imports into Sonarr |

## Why MediathekArr misses some programmes

MediathekArr searches the Mediathek by the series' **German name on
TheTVDB**. Without one it answers nothing, with or without a ruleset (measured
2026-12-03: *Wild Germany*, *Wild Austria* and *Universe (1987)* have no
German TVDB name, and MediathekArr answered in under a millisecond without
searching at all).

Even with a German name, matching Mediathek titles to TVDB episodes is
fragile: broadcasters title differently ("Die Uckermark" vs TVDB's "Wilde
Uckermark"). Measured: exact title matching found 2 of 5 current *Wildes
Deutschland* items and 95 of 250 *Universum* items.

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

Mediathek items expire, usually after weeks to months. What `list` shows
today may be gone next month.

**Wildes Österreich:** Sonarr's *Wild Austria* (TVDB 364902) is a 2018
two-parter whose German title is *Österreich – Die Kraft des Wassers*. If you
mean a different series called *Wildes Österreich*, add that one to Sonarr
first. On 2026-12-03 the Mediathek had nothing under either name.

### Where it lives

`machines/ernst/mediathek-get.py`, run inside `container@arr`
(`machines/ernst/containers/arr/mediathek-get.nix`), because that is where
Sonarr's API key is staged. The host command of the same name is a wrapper.
Downloads pass through `/srv/media/torrents/mediathek/manual/`, MediathekArr's
own tree on the library's dataset.

## Making MediathekArr find a programme itself

Two edits on third-party sites, with your own accounts. Both are drafts: a
ruleset cannot be tested locally, because MediathekArr only loads rulesets
from its community server.

**1. A German series name on TheTVDB** (thetvdb.com → the series → Edit →
Translations → German → name):

| TVDB id | Series | German name to add |
|---|---|---|
| 252410 | Wild Germany | `Wildes Deutschland` |
| 170601 | Universe (1987) | `Universum` |

MediathekArr's metadata server picks the name up from TVDB. After that, Sonarr
episode searches reach the Mediathek and MediathekArr's best-effort matching
applies.

**2. A ruleset** at mediathekarr.pcjones.de, for matching beyond best effort.
Strategy `ItemTitleExact`, minimum duration 35 minutes. The regex strips the
programme prefix and keeps the episode name:

| Topic | Title regex (field `title`) |
|---|---|
| `Wildes Deutschland` | `(?<=^(?:Wildes Deutschland\s*[–—-]\s*)?)\S.*` |
| `Universum` | `(?<=^(?:Universum\s*:\s*)?)\S.*` |

Expect the partial coverage measured above. `mediathek-get` stays the way to
fill the gaps.
