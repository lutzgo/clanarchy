# machines/ernst/book-cover.py
#
# book-cover <book-dir> <author> <title> [--no-lookup]
# book-cover --sweep <library-root> [--apply]
#
# Leaves <book-dir>/cover.jpg as a square cover Audiobookshelf can show:
#
#   1. a cover that is already square and >= MIN_SIDE px is kept as it is;
#   2. otherwise the iTunes Search API is asked for the book (audiobooks, then
#      albums) and its artwork taken at 3000 px — only when the title AND a
#      word of the author both match, so a wrong book's cover never lands;
#   3. otherwise a non-square cover (a YouTube thumbnail: 16:9 or 4:3 with the
#      square art inside bars) is cropped to the square art inside it.
#
# --sweep lists every book folder under a library root (a folder holding
# audio files, author = its first path component) that has no cover image
# beside the audio and none embedded in it — the books Audiobookshelf shows
# blank.  --apply then runs the steps above on each.
#
# Never fails the caller: every problem is logged and leaves the folder as it
# was.  Used by disc-rip (at `audiobook finish`) and yt-audio-import (every
# book folder a run touched).  Wrapped by book-cover.nix, which puts ffmpeg
# on PATH.

import json
import os
import re
import subprocess
import sys
import tempfile
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request

MIN_SIDE = 600
UA = "clanarchy-book-cover/1.0"
COVER_NAMES = ("cover.jpg", "cover.jpeg", "cover.png", "cover.webp")


def log(msg):
    print(f"book-cover: {msg}", flush=True)


def norm(s):
    s = unicodedata.normalize("NFKD", s)
    s = "".join(c for c in s if not unicodedata.combining(c)).lower()
    return " ".join(re.sub(r"[^a-z0-9]+", " ", s).split())


def dims(path):
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0",
         "-show_entries", "stream=width,height", "-of", "csv=p=0:s=x", path],
        capture_output=True, text=True, check=True).stdout.strip()
    w, h = out.split("x")[:2]
    return int(w), int(h)


def is_good(w, h):
    return min(w, h) >= MIN_SIDE and abs(w - h) <= 0.02 * max(w, h)


def title_variants(title):
    """The folder title, then without "(1988)"/"[…]" and without a subtitle
    after ":" — the forms the shop is likely to list a book under."""
    out = [title]
    bare = re.sub(r"\s*[(\[][^)\]]*[)\]]\s*", " ", title).strip()
    out.append(bare)
    out.append(bare.split(":")[0].strip())
    seen, res = set(), []
    for t in out:
        if norm(t) and norm(t) not in seen:
            seen.add(norm(t))
            res.append(t)
    return res


def shop_title(name):
    """A shop's collection name without "(Unabridged)", "[…]" or a subtitle."""
    return norm(re.sub(r"\([^)]*\)|\[[^\]]*\]", " ", name).split(":")[0])


_last_request = 0.0


def search(params):
    """One iTunes Search API call, paced and retried.

    The API allows about 20 calls a minute and answers more with 429 (or,
    sometimes, 403): measured 2026-12-04, a sweep of 48 books ran into it
    after ten.  So calls are spaced 3.2 s apart, and a refusal waits a
    minute and tries again, twice.
    """
    global _last_request
    url = "https://itunes.apple.com/search?" + urllib.parse.urlencode(params)
    for attempt in range(3):
        wait = _last_request + 3.2 - time.monotonic()
        if wait > 0:
            time.sleep(wait)
        _last_request = time.monotonic()
        try:
            req = urllib.request.Request(url, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=20) as r:
                return json.load(r).get("results", [])
        except urllib.error.HTTPError as e:
            if e.code not in (403, 429) or attempt == 2:
                raise
            log(f"iTunes says {e.code}; waiting a minute")
            time.sleep(60)
    return []


def itunes_lookup(author, title):
    """URL of a 3000 px cover for author/title, or None."""
    author_words = [w for w in norm(author).split() if len(w) >= 4]
    if not author_words:
        return None
    for t in title_variants(title):
        want_title = norm(t)
        for country in ("de", "us"):
            for media, entity in (("audiobook", "audiobook"), ("music", "album")):
                results = search({
                    "term": f"{author} {t}", "country": country,
                    "media": media, "entity": entity, "limit": 25})
                for res in results:
                    name = shop_title(res.get("collectionName") or "")
                    artist = norm(res.get("artistName") or "")
                    art = res.get("artworkUrl100") or ""
                    # The title itself, or a series prefix and then the
                    # title ("Pettersson und Findus. Pettersson kriegt …").
                    # Never a title that merely CONTAINS it: "Foundation"
                    # must not take "Foundation and Empire"'s cover.
                    if ((name == want_title or name.endswith(" " + want_title))
                            and any(w in artist.split() for w in author_words)
                            and "100x100bb" in art):
                        log(f"iTunes match: {res.get('artistName')} — {res.get('collectionName')}")
                        return art.replace("100x100bb", "3000x3000bb")
    return None


def download(url, dest):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=60) as r, open(dest, "wb") as f:
        f.write(r.read())


def art_box(path, w, h):
    """(x, y, side) of the square art inside a thumbnail with bars.

    The border colour is the top-left pixel; a column is content when more
    than 5 % of it differs from that colour.  The LONGEST run of content
    columns is the art, so a stray mark in a bar (Peter und der Wolf's
    thumbnail has one at the right edge) cannot widen the box the way
    ffmpeg's cropdetect lets it.
    """
    raw = subprocess.run(
        ["ffmpeg", "-nostdin", "-v", "error", "-i", path, "-frames:v", "1",
         "-vf", "format=gray", "-f", "rawvideo", "-"],
        capture_output=True, check=True).stdout
    if len(raw) < w * h:
        raise ValueError("short read from ffmpeg")
    bg = raw[0]

    def differs(v):
        return abs(v - bg) > 24

    def longest_run(flags):
        best, start = (0, 0), None
        for i, f in enumerate(flags + [False]):
            if f and start is None:
                start = i
            elif not f and start is not None:
                if i - start > best[1] - best[0]:
                    best = (start, i)
                start = None
        return best

    cols = [sum(differs(raw[y * w + x]) for y in range(0, h, 2)) > 0.05 * (h / 2)
            for x in range(w)]
    x0, x1 = longest_run(cols)
    if x1 - x0 < 16:
        x0, x1 = 0, w
    rows = [sum(differs(raw[y * w + x]) for x in range(x0, x1, 2)) > 0.05 * ((x1 - x0) / 2)
            for y in range(h)]
    y0, y1 = longest_run(rows)
    if y1 - y0 < 16:
        y0, y1 = 0, h
    # The art is square, and dark art next to a black bar reads as bar, so
    # the box found is the art or a slice of it: take its LONGER side, centred
    # on it and kept inside the image (Peter und der Wolf: 339 wide, 360 high).
    side = min(max(x1 - x0, y1 - y0), w, h)
    x = min(max(0, (x0 + x1 - side) // 2), w - side)
    y = min(max(0, (y0 + y1 - side) // 2), h - side)
    return x, y, side


def install(tmp, folder, keep_name="cover.jpg"):
    os.chmod(tmp, 0o660)
    os.replace(tmp, os.path.join(folder, keep_name))
    for n in COVER_NAMES:
        p = os.path.join(folder, n)
        if n != keep_name and os.path.exists(p):
            os.remove(p)


AUDIO = (".mp3", ".m4a", ".m4b", ".opus", ".ogg", ".flac", ".aac", ".wma")
IMAGES = (".jpg", ".jpeg", ".png", ".webp")


def has_embedded_art(path):
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v",
         "-show_entries", "stream_disposition=attached_pic", "-of", "csv=p=0", path],
        capture_output=True, text=True).stdout
    return "1" in out.split()


DISC_DIR = re.compile(r"^(cd|disc|disk|teil|part)\s*\d+$", re.I)


def sweep(root, apply):
    todo, seen = [], set()
    for d, subdirs, files in os.walk(root):
        subdirs[:] = sorted(x for x in subdirs if not x.startswith("."))
        audio = sorted(f for f in files if f.lower().endswith(AUDIO))
        if not audio:
            continue
        # "CD 1", "Disc 2", … are parts of the book in the folder above, as
        # Audiobookshelf reads them; the cover belongs there.
        book = os.path.dirname(d) if DISC_DIR.match(os.path.basename(d)) else d
        rel = os.path.relpath(book, root)
        if rel == "." or book in seen:
            continue
        seen.add(book)
        if any(f.lower().endswith(IMAGES) for f in os.listdir(book)):
            continue
        if has_embedded_art(os.path.join(d, audio[0])):
            continue
        todo.append((book, rel.split(os.sep)[0], os.path.basename(book)))
    for d, author, title in todo:
        print(f"{'fixing' if apply else 'no cover'}: {author} / {title}", flush=True)
        if apply:
            main([d, author, title])
    if not apply and todo:
        print(f"{len(todo)} book(s) without a cover; --apply to look them up")
    return 0


def main(argv):
    if argv[:1] == ["--sweep"]:
        if len(argv) not in (2, 3) or (len(argv) == 3 and argv[2] != "--apply"):
            print("usage: book-cover --sweep <library-root> [--apply]", file=sys.stderr)
            return 2
        return sweep(argv[1], len(argv) == 3)
    args = [a for a in argv if a != "--no-lookup"]
    if len(args) != 3:
        print("usage: book-cover <book-dir> <author> <title> [--no-lookup]", file=sys.stderr)
        return 2
    folder, author, title = args
    lookup = "--no-lookup" not in argv

    current = next((os.path.join(folder, n) for n in COVER_NAMES
                    if os.path.exists(os.path.join(folder, n))), None)
    cw = ch = 0
    if current:
        try:
            cw, ch = dims(current)
        except Exception as e:
            log(f"cannot read {current}: {e}")
            current = None
    if current and is_good(cw, ch):
        log(f"keeping {current} ({cw}x{ch})")
        return 0

    if lookup:
        try:
            url = itunes_lookup(author, title)
            if url:
                fd, tmp = tempfile.mkstemp(suffix=".jpg", dir=folder, prefix=".cover-")
                os.close(fd)
                try:
                    download(url, tmp)
                    w, h = dims(tmp)
                    if is_good(w, h):
                        install(tmp, folder)
                        log(f"cover.jpg from iTunes ({w}x{h})")
                        return 0
                    log(f"iTunes artwork unusable ({w}x{h})")
                finally:
                    if os.path.exists(tmp):
                        os.remove(tmp)
            else:
                log(f"no iTunes match for {author} — {title}")
        except Exception as e:
            log(f"iTunes lookup failed: {e}")

    if current and abs(cw - ch) > 0.02 * max(cw, ch):
        try:
            x, y, side = art_box(current, cw, ch)
            fd, tmp = tempfile.mkstemp(suffix=".jpg", dir=folder, prefix=".cover-")
            os.close(fd)
            try:
                subprocess.run(
                    ["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", current,
                     "-frames:v", "1", "-vf", f"crop={side}:{side}:{x}:{y}",
                     "-q:v", "2", tmp], check=True)
                install(tmp, folder)
                log(f"cropped {cw}x{ch} to the {side}x{side} art at {x},{y}")
            finally:
                if os.path.exists(tmp):
                    os.remove(tmp)
        except Exception as e:
            log(f"crop failed: {e}")
    elif not current:
        log("no cover")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
