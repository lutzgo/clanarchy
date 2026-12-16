"""Keep one Immich album per month ("YYYY/MM") for the key's owner.

  sync             add every timeline/archive asset to its capture month's
                   album, creating albums as needed; incremental via a state
                   file (assets updated since the last run), full without one
  cleanup [--apply]
                   delete the import's folder albums (names containing " / ",
                   and the LEFTOVERS),
                   first folding the ones named in TOPICS into one album each.
                   Without --apply it only prints what it would do.

Only the Immich API is used; deleting an album never deletes assets.
"""

import argparse
import datetime
import json
import os
import re
import sys

import requests

MONTH = re.compile(r"^\d{4}/\d{2}$")
FOLDER_SEP = " / "
# last path segment (case-insensitive) -> album that collects them
TOPICS = {"gehäkelt": "Gehäkelt"}
# import leftovers without a " / " in their name, deleted with the rest
LEFTOVERS = {"Bilder", "Camera", "Signal"}
VISIBLE = {"visibility": {"in": ["timeline", "archive"]}}
BATCH = 1000


class Immich:
    def __init__(self, server, key):
        self.base = server.rstrip("/") + "/api"
        self.s = requests.Session()
        self.s.headers.update({"x-api-key": key, "Accept": "application/json"})

    def call(self, method, path, body=None):
        r = self.s.request(method, self.base + path, json=body, timeout=120)
        if r.status_code >= 400:
            sys.exit(f"{method} {path}: HTTP {r.status_code} {r.text[:300]}")
        return r.json() if r.content else None

    def search(self, flt):
        """Yield every asset matching the filter, 1000 per request."""
        body = {"filter": flt, "size": BATCH}
        while True:
            page = self.call("POST", "/search/metadata", body)["assets"]
            yield from page["items"]
            if not page.get("nextCursor"):
                return
            body["cursor"] = page["nextCursor"]

    def owned_albums(self):
        return self.call("GET", "/albums?isOwned=true")

    def create_album(self, name, ids):
        album = self.call("POST", "/albums", {"albumName": name})
        self.add(album["id"], ids)
        return album["id"]

    def add(self, album_id, ids):
        """Add assets; ones already in the album are reported, not errors."""
        added = 0
        for i in range(0, len(ids), BATCH):
            res = self.call("PUT", f"/albums/{album_id}/assets",
                            {"ids": ids[i:i + BATCH]})
            added += sum(1 for r in res if r.get("success"))
        return added


def month_of(asset):
    # localDateTime is the capture time as the camera saw it: 2024-05-17T…
    return asset["localDateTime"][:7].replace("-", "/")


def sync(im, state_file):
    since = None
    if os.path.exists(state_file):
        with open(state_file) as f:
            since = json.load(f).get("since")
    started = datetime.datetime.now(datetime.timezone.utc)

    flt = dict(VISIBLE)
    if since:
        flt["updatedAt"] = {"gte": since}
    # Search also returns a partner's shared assets; months hold only our own.
    me = im.call("GET", "/users/me")["id"]
    by_month = {}
    for a in im.search(flt):
        if a["ownerId"] == me:
            by_month.setdefault(month_of(a), []).append(a["id"])

    albums = {a["albumName"]: a["id"] for a in im.owned_albums()
              if MONTH.match(a["albumName"])}
    created = added = 0
    for month in sorted(by_month):
        ids = by_month[month]
        if month in albums:
            added += im.add(albums[month], ids)
        else:
            im.create_album(month, ids)
            created += 1
            added += len(ids)

    mode = f"since {since}" if since else "full scan"
    print(f"sync ({mode}): {sum(map(len, by_month.values()))} assets seen, "
          f"{created} albums created, {added} assets added")
    # five minutes of overlap: an asset updated while this ran is seen again
    nxt = started - datetime.timedelta(minutes=5)
    tmp = state_file + ".tmp"
    with open(tmp, "w") as f:
        json.dump({"since": nxt.isoformat().replace("+00:00", "Z")}, f)
    os.replace(tmp, state_file)


def cleanup(im, apply):
    albums = im.owned_albums()

    def doomed(name):
        return FOLDER_SEP in name or name in LEFTOVERS

    folder = [a for a in albums if doomed(a["albumName"])]
    existing = {a["albumName"]: a["id"] for a in albums}
    topics = {}
    for a in folder:
        last = a["albumName"].split(FOLDER_SEP)[-1].strip().lower()
        if last in TOPICS:
            topics.setdefault(TOPICS[last], []).append(a)

    print(f"{len(albums)} owned albums, {len(folder)} to delete, "
          f"{len(albums) - len(folder)} kept")
    for target, srcs in sorted(topics.items()):
        n = sum(a["assetCount"] for a in srcs)
        print(f"  fold {len(srcs)} albums ({n} assets) into '{target}'")
    kept = sorted(a["albumName"] for a in albums if not doomed(a["albumName"]))
    print("  kept:", ", ".join(kept))
    if not apply:
        print("dry run: nothing changed (add --apply)")
        return

    for target, srcs in sorted(topics.items()):
        ids = sorted({x["id"] for a in srcs
                      for x in im.search(
                          dict(VISIBLE, albumIds={"any": [a["id"]]}))})
        if target in existing:
            im.add(existing[target], ids)
        else:
            im.create_album(target, ids)
        print(f"'{target}': {len(ids)} assets")
    for a in folder:
        im.call("DELETE", f"/albums/{a['id']}")
    print(f"deleted {len(folder)} folder albums")


def main():
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--server", default="http://127.0.0.1:2283")
    p.add_argument("--key-env", required=True,
                   help="name of the environment variable holding the API key")
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("sync")
    s.add_argument("--state-file", required=True)
    c = sub.add_parser("cleanup")
    c.add_argument("--apply", action="store_true")
    args = p.parse_args()

    key = os.environ.get(args.key_env, "")
    if not key:
        sys.exit(f"{args.key_env} is empty; run clan vars generate ernst")
    im = Immich(args.server, key)
    if args.cmd == "sync":
        sync(im, args.state_file)
    else:
        cleanup(im, args.apply)


if __name__ == "__main__":
    main()
