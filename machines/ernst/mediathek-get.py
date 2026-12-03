# machines/ernst/mediathek-get.py — body of `mediathek-get`.
#
# NOT standalone: containers/arr/mediathek-get.nix substitutes the @…@ tool
# paths and runs it INSIDE container@arr, where Sonarr's API key is staged
# (/run/arr-api-keys, by arr-api-keys.service) and /srv/media is mounted.
# The host command of the same name is a wrapper around `nixos-container run`.
#
# What it is for: Mediathek episodes that MediathekArr misses or would file
# under the wrong number.  MediathekArr labels releases with ITS metadata's
# episode numbers and Sonarr imports by number; where the two disagree
# (measured 2026-12-03: Wild Germany S01E01–E05, rotated titles) an automatic
# grab files the wrong episode.  This tool imports under SONARR's numbering,
# by a title match the operator sees.  See docs/guides/mediathek.md.
#
#   mediathek-get list <series> [query]   Mediathek items + suggested episode
#   mediathek-get get <n>[=SxxEyy] …      download item n of the last list,
#                                          import into Sonarr as that episode
#
# Nothing is imported on a guess the operator has not seen: `get` uses the
# suggestion that `list` printed, or the episode given explicitly.
import difflib
import json
import os
import re
import subprocess
import sys
import time
import unicodedata
import urllib.parse
import urllib.request

CURL = "@curl@"
FFMPEG = "@ffmpeg@"
FFPROBE = "@ffprobe@"
SONARR = "http://localhost:8989/api/v3"
KEY_FILE = "/run/arr-api-keys/sonarr-api-key"
MVW = "https://mediathekviewweb.de/api/query"
META = "https://mediathekarr.pcjones.de/api/v1/get_show.php?tvdbid={}"
STATE = "/var/lib/mediathek-get"
WORK = "/srv/media/torrents/mediathek/manual"   # same dataset as the library
MEDIA_GID = 3000
QUALITY = {1080: (3, "WEBDL-1080p"), 720: (5, "WEBDL-720p"), 480: (8, "WEBDL-480p")}
GERMAN = {"id": 4, "name": "German"}
DRY = os.environ.get("DRY") == "1"
UA = {"User-Agent": "mediathek-get (clanarchy)"}


def die(msg):
    print(f"mediathek-get: {msg}", file=sys.stderr)
    sys.exit(1)


def http_json(url, data=None, headers=None, method=None):
    h = dict(UA, **(headers or {}))
    body = None
    if data is not None:
        body = data if isinstance(data, bytes) else json.dumps(data).encode()
        h.setdefault("Content-Type", "application/json")
    req = urllib.request.Request(url, data=body, headers=h, method=method)
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def sonarr(path, data=None, method=None):
    with open(KEY_FILE) as f:
        key = f.read().strip()
    return http_json(f"{SONARR}/{path}", data, {"X-Api-Key": key}, method)


def norm(t):
    t = unicodedata.normalize("NFKC", t or "").lower()
    t = re.sub(r"\((audiodeskription|mit gebärdensprache|ut|\d+/\d+|teil \d+)\)", " ", t)
    t = re.sub(r"[–—\-:,.!?\"'„“]", " ", t)
    return re.sub(r"\s+", " ", t).strip()


def find_series(arg):
    series = sonarr("series")
    if arg.isdigit():
        hit = [s for s in series if s["id"] == int(arg)]
    else:
        hit = [s for s in series if arg.lower() in s["title"].lower()]
    if len(hit) != 1:
        die(f"'{arg}' matches {len(hit)} series in Sonarr: "
            + ", ".join(f"{s['id']} {s['title']}" for s in hit[:8]))
    return hit[0]


def episodes(series):
    """Sonarr's episodes, titled: Sonarr's title, or the German one from
    MediathekArr's metadata where season, episode AND airdate agree (Sonarr
    shows "TBA" for most of Universum)."""
    eps = [e for e in sonarr(f"episode?seriesId={series['id']}") if e["seasonNumber"] > 0]
    try:
        meta = http_json(META.format(series["tvdbId"]))
        meta = meta.get("data", meta)
        de = {(m["seasonNumber"], m["episodeNumber"]): m for m in meta.get("episodes") or []}
    except Exception:
        de = {}
    for e in eps:
        m = de.get((e["seasonNumber"], e["episodeNumber"]))
        title = e.get("title") or ""
        if (not title or title == "TBA") and m and m.get("name"):
            if not (m.get("aired") and e.get("airDate")) or m["aired"] == e["airDate"]:
                title = m["name"]
        e["_title"] = title
    return eps


MIN_SCORE = 0.75


def part(t):
    """The part number of a multi-part episode: "(2/2)", "(2)", "Teil 2"."""
    m = re.search(r"\((\d+)(?:/\d+)?\)|\bteil (\d+)\b", t or "", re.I)
    return int(m[1] or m[2]) if m else None


def suggest(item_title, topic, eps):
    raw = re.sub(rf"^\s*{re.escape(topic)}\s*[:–—\-]*\s*", "", item_title, flags=re.I)
    t, tp = norm(raw), part(raw)
    best, score = None, 0.0
    for e in eps:
        n = norm(e["_title"])
        if not n or n == "tba":
            continue
        # Both name a part and they differ: never the same episode.
        # Measured: "Österreichs Erbe … (2/2)" scored 0.94 against part (1).
        ep = part(e["_title"])
        if tp and ep and tp != ep:
            continue
        s = difflib.SequenceMatcher(None, t, n).ratio()
        if len(min(t, n, key=len)) >= 6 and (t in n or n in t):
            s = max(s, 0.9)
        if s > score:
            best, score = e, s
    return best, score


def code(e):
    return f"S{e['seasonNumber']:02d}E{e['episodeNumber']:02d}"


def scan(series, query, only_missing=False):
    """Mediathek items for one topic, each with its suggested Sonarr episode."""
    res = http_json(MVW, json.dumps({
        "queries": [{"fields": ["topic"], "query": query}],
        "sortBy": "timestamp", "sortOrder": "desc", "size": 500,
        "duration_min": 1200,
    }).encode(), {"Content-Type": "text/plain"})["result"]["results"]
    eps = episodes(series)
    rows, seen = [], set()
    for r in res:
        if re.search(r"audiodeskription|gebärdensprache|hörfassung", r["title"], re.I):
            continue
        # The Mediathek search is fuzzy on topics: "universum" also returns
        # "Universum History", a different ORF series.
        if norm(r["topic"]) != norm(query):
            continue
        key = norm(r["title"])
        if key in seen:
            continue
        seen.add(key)
        e, s = suggest(r["title"], r["topic"], eps)
        ok = e is not None and s >= MIN_SCORE
        if only_missing and ok and e["hasFile"]:
            continue
        rows.append({
            "title": r["title"], "channel": r["channel"], "topic": r["topic"],
            "minutes": round(r["duration"] / 60),
            "url": r.get("url_video_hd") or r.get("url_video"),
            "episodeId": e["id"] if ok else None,
            "code": code(e) if ok else None,
            "epTitle": e["_title"] if ok else None,
            "hasFile": bool(ok and e["hasFile"]),
            "score": round(s, 2),
        })
    return rows


def cmd_list(args):
    only_missing = "--missing" in args
    args = [a for a in args if a != "--missing"]
    if not args:
        die("usage: mediathek-get list <series id|title> [mediathek topic] [--missing]")
    series = find_series(args[0])
    query = " ".join(args[1:]) or series["title"]
    rows = scan(series, query, only_missing)
    os.makedirs(STATE, exist_ok=True)
    with open(f"{STATE}/last.json", "w") as f:
        json.dump({"seriesId": series["id"], "series": series["title"], "rows": rows}, f)
    shown = "missing or unmatched " if only_missing else ""
    print(f"{series['title']} (Sonarr {series['id']}) — Mediathek topic '{query}': {len(rows)} {shown}item(s)\n")
    for i, r in enumerate(rows, 1):
        if r["code"]:
            mark = "have file" if r["hasFile"] else "MISSING"
            sug = f"→ {r['code']} {r['epTitle'][:40]} ({r['score']}, {mark})"
        else:
            sug = "→ no confident match: give one, e.g. =S01E05"
        print(f"{i:3}  {r['channel']:<5} {r['minutes']:3}m  {r['title'][:58]:<58}  {sug}")
    if rows:
        print("\nNext: mediathek-get get <n> [<n>=SxxEyy …]   (n from this list)")


def episode_by_code(series_id, c):
    m = re.fullmatch(r"S(\d+)E(\d+)", c, re.I)
    if not m:
        die(f"'{c}' is not SxxEyy")
    s, n = int(m[1]), int(m[2])
    hit = [e for e in sonarr(f"episode?seriesId={series_id}")
           if e["seasonNumber"] == s and e["episodeNumber"] == n]
    if not hit:
        die(f"{c} does not exist in this series in Sonarr")
    return hit[0]


def cmd_get(args):
    try:
        with open(f"{STATE}/last.json") as f:
            last = json.load(f)
    except FileNotFoundError:
        die("no list yet: mediathek-get list <series> [topic]")
    if not args:
        die("usage: mediathek-get get <n>[=SxxEyy] …")
    jobs = []
    for a in args:
        n, _, c = a.partition("=")
        if not n.isdigit() or not 1 <= int(n) <= len(last["rows"]):
            die(f"'{n}' is not a row of the last list (1–{len(last['rows'])})")
        row = last["rows"][int(n) - 1]
        if c:
            e = episode_by_code(last["seriesId"], c)
            eid, ecode = e["id"], code(e)
        elif row["episodeId"]:
            eid, ecode = row["episodeId"], row["code"]
        else:
            die(f"row {n} has no confident match — say which episode: {n}=SxxEyy")
        jobs.append((row, eid, ecode))
    for row, eid, ecode in jobs:
        fetch_and_import(last, row, eid, ecode)


def fetch_and_import(last, row, eid, ecode):
    safe = re.sub(r"[^\w .()-]", "", f"{last['series']} - {ecode}").strip()
    print(f"\n{ecode} ← {row['title']}\n    {row['url']}")
    if DRY:
        print("    DRY: not downloading")
        return
    os.makedirs(WORK, exist_ok=True)
    os.chown(WORK, 0, MEDIA_GID)
    os.chmod(WORK, 0o2775)
    part, mkv = f"{WORK}/{safe}.mp4.part", f"{WORK}/{safe}.mkv"
    subprocess.run([CURL, "-fL", "--retry", "3", "-C", "-", "-o", part, row["url"]], check=True)
    # MKV with the audio tagged German: Sonarr and Jellyfin read the tag, and
    # a broadcaster MP4 carries none.  -c copy: no re-encode.
    subprocess.run([FFMPEG, "-nostdin", "-loglevel", "error", "-y", "-i", part, "-map", "0",
                    "-c", "copy", "-metadata:s:a", "language=deu", "-metadata", f"title={row['title']}",
                    mkv], check=True)
    os.remove(part)
    os.chown(mkv, 0, MEDIA_GID)
    os.chmod(mkv, 0o664)
    h = int(subprocess.run([FFPROBE, "-v", "error", "-select_streams", "v:0", "-show_entries",
                            "stream=height", "-of", "csv=p=0", mkv],
                           check=True, capture_output=True, text=True).stdout.strip() or 0)
    qid, qname = QUALITY[1080 if h >= 1000 else 720 if h >= 700 else 480]
    cmd = sonarr("command", {
        "name": "ManualImport", "importMode": "move",
        "files": [{
            "path": mkv, "seriesId": last["seriesId"], "episodeIds": [eid],
            "quality": {"quality": {"id": qid, "name": qname}, "revision": {"version": 1, "real": 0, "isRepack": False}},
            "languages": [GERMAN], "releaseGroup": row["channel"], "indexerFlags": 0,
            "releaseType": "singleEpisode",
        }],
    })
    for _ in range(120):
        st = sonarr(f"command/{cmd['id']}")
        if st["status"] in ("completed", "failed", "aborted"):
            break
        time.sleep(2)
    ok = st.get("result") == "successful" and not os.path.exists(mkv)
    print(f"    {qname}, Sonarr: {st.get('message') or st['status']}" + ("" if ok else "  ← CHECK"))
    if not ok:
        die(f"import did not take the file; it is still at {mkv}")


# ── the wish list ────────────────────────────────────────────────────────────
#
# `want` records episodes that are not in the Mediathek yet; `watch` (daily,
# mediathek-get-watch.timer) fetches each one as soon as an item matches it.
# UNATTENDED, so stricter than `get`: only a row whose suggestion IS the
# wanted episode, at score >= 0.9.  A weaker match is logged, never fetched.
WANTS = f"{STATE}/wants.json"
WATCH_SCORE = 0.9


def load_wants():
    try:
        with open(WANTS) as f:
            return json.load(f)
    except FileNotFoundError:
        return []


def save_wants(w):
    os.makedirs(STATE, exist_ok=True)
    with open(WANTS + ".tmp", "w") as f:
        json.dump(w, f, indent=1, ensure_ascii=False)
    os.replace(WANTS + ".tmp", WANTS)


def cmd_want(args):
    if len(args) < 3:
        die("usage: mediathek-get want <series id|title> <mediathek topic> <SxxEyy> …")
    series = find_series(args[0])
    topic, codes = args[1], args[2:]
    wants = load_wants()
    for c in codes:
        e = episode_by_code(series["id"], c)
        if any(w["episodeId"] == e["id"] for w in wants):
            print(f"{code(e)} is already wanted")
            continue
        title = next((x["_title"] for x in episodes(series) if x["id"] == e["id"]), e.get("title"))
        wants.append({"seriesId": series["id"], "series": series["title"], "topic": topic,
                      "episodeId": e["id"], "code": code(e), "title": title})
        print(f"wanted: {series['title']} {code(e)} {title}  (Mediathek topic '{topic}')")
    save_wants(wants)


def cmd_wants(_args):
    wants = load_wants()
    if not wants:
        print("nothing wanted")
    for i, w in enumerate(wants, 1):
        print(f"{i:3}  {w['series']} {w['code']} {w['title']}  (topic '{w['topic']}')")


def cmd_unwant(args):
    wants = load_wants()
    if len(args) != 1 or not args[0].isdigit() or not 1 <= int(args[0]) <= len(wants):
        die(f"usage: mediathek-get unwant <n>   (n from `mediathek-get wants`, 1–{len(wants)})")
    w = wants.pop(int(args[0]) - 1)
    save_wants(wants)
    print(f"no longer wanted: {w['series']} {w['code']} {w['title']}")


def cmd_watch(_args):
    wants = load_wants()
    if not wants:
        print("watch: nothing wanted")
        return
    keep = []
    for (sid, topic), group in groupby_key(wants):
        series = find_series(str(sid))
        have = {e["id"] for e in sonarr(f"episode?seriesId={sid}") if e["hasFile"]}
        rows = scan(series, topic)
        for w in group:
            if w["episodeId"] in have:
                print(f"watch: {w['series']} {w['code']} is in the library now — dropped from the list")
                continue
            hits = [r for r in rows if r["episodeId"] == w["episodeId"]]
            best = max(hits, key=lambda r: r["score"], default=None)
            if best is None:
                print(f"watch: {w['series']} {w['code']} {w['title']}: not in the Mediathek")
                keep.append(w)
            elif best["score"] < WATCH_SCORE:
                print(f"watch: {w['series']} {w['code']}: only a weak match ({best['score']}) "
                      f"'{best['title']}' — not fetched; `list` + `get` it by hand if it is right")
                keep.append(w)
            else:
                try:
                    fetch_and_import({"seriesId": sid, "series": w["series"]}, best, w["episodeId"], w["code"])
                except SystemExit:
                    keep.append(w)
                    continue
                if DRY:
                    keep.append(w)   # nothing was fetched
    save_wants(keep)


def groupby_key(wants):
    groups = {}
    for w in wants:
        groups.setdefault((w["seriesId"], w["topic"]), []).append(w)
    return groups.items()


def main():
    if len(sys.argv) < 2 or sys.argv[1] in ("-h", "--help", "help"):
        print("usage: mediathek-get list <series id|title> [mediathek topic] [--missing]\n"
              "       mediathek-get get <n>[=SxxEyy] …      (DRY=1 to preview)\n"
              "       mediathek-get want <series> <topic> <SxxEyy> …   fetch once it appears\n"
              "       mediathek-get wants | unwant <n> | watch")
        return
    {"list": cmd_list, "get": cmd_get, "want": cmd_want, "wants": cmd_wants,
     "unwant": cmd_unwant, "watch": cmd_watch}.get(sys.argv[1], lambda _: die(f"unknown command {sys.argv[1]}"))(sys.argv[2:])


main()
