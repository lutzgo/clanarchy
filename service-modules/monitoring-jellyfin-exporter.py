# service-modules/monitoring-jellyfin-exporter.py
#
# Prometheus metrics from Jellyfin's API: what is playing, how, and how big the
# library is. Jellyfin's own /metrics (the `jellyfin` job) is ASP.NET and .NET
# runtime only — no sessions, no streams — and nixpkgs has no Jellyfin
# exporter, so this is the small one the dashboard needs. Standard library
# only. Runs inside the monitoring container (the one place on ernst that
# reaches Jellyfin on the Services VLAN), on loopback, scraped by Prometheus.
#
#   jellyfin_up                       1 when the API answered this scrape
#   jellyfin_sessions                 sessions active in the last 15 minutes
#   jellyfin_now_playing{…}           1 per playing session: user, client,
#                                     device, type, title, play_method
#                                     (DirectPlay | DirectStream | Transcode),
#                                     paused, hw (hardware acceleration or "")
#   jellyfin_stream_bitrate_bytes_per_second{…}
#                                     the transcode's bitrate, same labels
#   jellyfin_library_items{type}      /Items/Counts (cached 5 minutes)
#   jellyfin_users                    number of users (cached 5 minutes)
#
# usage: monitoring-jellyfin-exporter.py <listen-host> <port> <jellyfin-url> <key-file>

import json
import sys
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CACHE_SECONDS = 300
LIBRARY_TYPES = {
    "MovieCount": "movie", "SeriesCount": "series", "EpisodeCount": "episode",
    "SongCount": "song", "AlbumCount": "album", "ArtistCount": "artist",
    "MusicVideoCount": "music_video", "BoxSetCount": "box_set",
    "BookCount": "book", "TrailerCount": "trailer",
}


def esc(v):
    return str(v).replace("\\", "\\\\").replace("\n", " ").replace('"', '\\"')


def meta(name, help_):
    return [f"# HELP {name} {help_}", f"# TYPE {name} gauge"]


def labels(d):
    return "{" + ",".join(f'{k}="{esc(v)}"' for k, v in d.items()) + "}"


class Jellyfin:
    def __init__(self, url, key_file):
        self.url = url.rstrip("/")
        self.key_file = key_file
        self.cache = (0.0, None, None)

    def get(self, path):
        with open(self.key_file) as f:
            key = f.read().strip()
        req = urllib.request.Request(
            self.url + path,
            headers={"Authorization": f'MediaBrowser Token="{key}"',
                     "Accept": "application/json"})
        with urllib.request.urlopen(req, timeout=10) as r:
            return json.load(r)

    def library(self):
        at, counts, users = self.cache
        if counts is None or time.monotonic() - at > CACHE_SECONDS:
            counts = self.get("/Items/Counts")
            users = len(self.get("/Users"))
            self.cache = (time.monotonic(), counts, users)
        return counts, users

    def metrics(self):
        out = []
        try:
            sessions = self.get("/Sessions?activeWithinSeconds=900")
            counts, users = self.library()
        except Exception as e:  # noqa: BLE001 — any failure is "down"
            print(f"jellyfin-exporter: {e}", file=sys.stderr, flush=True)
            return "\n".join(meta("jellyfin_up", "1 when Jellyfin's API answered this scrape.") + ["jellyfin_up 0"]) + "\n"

        out += meta("jellyfin_up", "1 when Jellyfin's API answered this scrape.") + ["jellyfin_up 1"]
        out += meta("jellyfin_sessions", "Sessions active in the last 15 minutes.") + [f"jellyfin_sessions {len(sessions)}"]
        out += meta("jellyfin_now_playing", "1 per session that is playing something.")
        rates = meta("jellyfin_stream_bitrate_bytes_per_second", "Bitrate of a transcoding stream.")
        for s in sessions:
            item = s.get("NowPlayingItem")
            if not item:
                continue
            state = s.get("PlayState") or {}
            tc = s.get("TranscodingInfo") or {}
            title = item.get("Name", "")
            if item.get("SeriesName"):
                title = f'{item["SeriesName"]} – {title}'
            lab = labels({
                "user": s.get("UserName", ""),
                "client": s.get("Client", ""),
                "device": s.get("DeviceName", ""),
                "type": item.get("Type", ""),
                "title": title,
                "play_method": state.get("PlayMethod", ""),
                "paused": str(bool(state.get("IsPaused"))).lower(),
                "hw": tc.get("HardwareAccelerationType") or "",
            })
            out.append(f"jellyfin_now_playing{lab} 1")
            if tc.get("Bitrate"):
                rates.append(f"jellyfin_stream_bitrate_bytes_per_second{lab} {int(tc['Bitrate']) // 8}")
        out += rates

        out += meta("jellyfin_library_items", "Items in the library by type (cached 5 minutes).")
        for key, kind in LIBRARY_TYPES.items():
            if key in counts:
                out.append(f'jellyfin_library_items{{type="{kind}"}} {int(counts[key])}')
        out += meta("jellyfin_users", "Jellyfin users (cached 5 minutes).") + [f"jellyfin_users {users}"]
        return "\n".join(out) + "\n"


def main(argv):
    host, port, url, key_file = argv
    jf = Jellyfin(url, key_file)

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path.split("?")[0] != "/metrics":
                self.send_error(404)
                return
            body = jf.metrics().encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; version=0.0.4")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    ThreadingHTTPServer((host, int(port)), Handler).serve_forever()


if __name__ == "__main__":
    main(sys.argv[1:])
