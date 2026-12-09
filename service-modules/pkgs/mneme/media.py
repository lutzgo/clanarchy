"""Read-only tools over Jellyfin and Immich, with the same interface as `tools.Toolbox`
(`schemas`, `owns`, `call`), so `mcp_endpoint` can serve them.

Only GET requests and Immich's two search POSTs are issued; nothing here can change a library.
"""

from __future__ import annotations

import logging
from typing import Any

import aiohttp

from tools import _clip, _fn

_LOG = logging.getLogger("mneme.media")
_TIMEOUT = aiohttp.ClientTimeout(total=30)
_KINDS = {
    "movie": "Movie",
    "series": "Series",
    "episode": "Episode",
    "album": "MusicAlbum",
    "song": "Audio",
    "book": "Book,AudioBook",
}
_STR = {"type": "string"}
_LIMIT = {"type": "integer", "description": "How many results, 1-20. Default 8."}
_KIND = {"type": "string", "enum": sorted(_KINDS), "description": "Restrict to one kind."}


def _limit(value: Any, default: int = 8) -> int:
    try:
        return max(1, min(int(value or default), 20))
    except (TypeError, ValueError):
        return default


def jellyfin_line(item: dict) -> str:
    """One library item as a line: kind, title, year, and where an episode belongs."""
    name = item.get("Name", "?")
    if item.get("Type") == "Episode" and item.get("SeriesName"):
        s, e = item.get("ParentIndexNumber"), item.get("IndexNumber")
        code = f" S{s:02d}E{e:02d}" if isinstance(s, int) and isinstance(e, int) else ""
        name = f"{item['SeriesName']}{code}: {name}"
    elif item.get("AlbumArtist"):
        name = f"{item['AlbumArtist']}: {name}"
    year = f" ({item['ProductionYear']})" if item.get("ProductionYear") else ""
    return f"- {item.get('Type', '?')}: {name}{year}"


def immich_line(asset: dict, public_base: str) -> str:
    """One photo or video as a line: date, place, people, link."""
    exif = asset.get("exifInfo") or {}
    place = ", ".join(p for p in (exif.get("city"), exif.get("country")) if p)
    people = ", ".join(p["name"] for p in asset.get("people") or [] if p.get("name"))
    parts = [str(asset.get("localDateTime") or asset.get("fileCreatedAt") or "")[:10]]
    parts += [x for x in (place, people) if x]
    link = f"{public_base}/photos/{asset.get('id')}" if public_base else str(asset.get("id"))
    return f"- {' · '.join(parts)} · {link}"


class MediaTools:
    def __init__(
        self,
        *,
        jellyfin_url: str = "",
        jellyfin_key: str = "",
        immich_url: str = "",
        immich_key: str = "",
        session_factory=None,
    ) -> None:
        self.jellyfin_url = jellyfin_url.rstrip("/")
        self.jellyfin_key = jellyfin_key
        self.immich_url = immich_url.rstrip("/")
        self.immich_key = immich_key
        self._session_factory = session_factory

    def schemas(self) -> list[dict]:
        out: list[dict] = []
        if self.jellyfin_url and self.jellyfin_key:
            out += [
                _fn("media_search", "Search the household's Jellyfin library (films, series, music, books) by title.",
                    {"query": _STR, "kind": _KIND, "limit": _LIMIT}, ["query"]),
                _fn("media_latest", "What was added to the Jellyfin library most recently.",
                    {"kind": _KIND, "limit": _LIMIT}, []),
                _fn("media_now_playing", "What is being played from Jellyfin right now, and on which device.", {}, []),
            ]
        if self.immich_url and self.immich_key:
            out += [
                _fn("photo_search",
                    "Search the household's photo library (Immich) by what is in the picture. "
                    "Dates are ISO (2026-07-01). Returns dates, places, people and links, not images.",
                    {"query": _STR, "after": _STR, "before": _STR, "limit": _LIMIT}, ["query"]),
                _fn("photo_albums", "List the photo albums with their date range and size.", {}, []),
            ]
        return out

    def owns(self, name: str) -> bool:
        return name in {s["function"]["name"] for s in self.schemas()}

    async def call(self, name: str, args: dict[str, Any], *, source: str = "") -> str:
        try:
            if name == "media_search":
                return await self._jellyfin_items(args.get("kind"), _limit(args.get("limit")), searchTerm=args.get("query", ""))
            if name == "media_latest":
                return await self._jellyfin_items(
                    args.get("kind") or "movie,series", _limit(args.get("limit")), SortBy="DateCreated", SortOrder="Descending"
                )
            if name == "media_now_playing":
                return await self._jellyfin_sessions()
            if name == "photo_search":
                return await self._photo_search(args, _limit(args.get("limit")))
            if name == "photo_albums":
                return await self._photo_albums()
        except Exception as err:  # noqa: BLE001 - a tool must not kill the turn
            _LOG.exception("tool %s failed", name)
            return f"The tool failed: {type(err).__name__}: {err}"
        return f"Unknown tool {name}."

    async def _get(self, url: str, headers: dict, *, params: dict | None = None, body: dict | None = None) -> Any:
        session = self._session_factory()
        request = session.post(url, headers=headers, json=body, timeout=_TIMEOUT) if body is not None else \
            session.get(url, headers=headers, params=params, timeout=_TIMEOUT)
        async with request as resp:
            if resp.status in (401, 403):
                raise RuntimeError(f"the server refused the API key (HTTP {resp.status})")
            if resp.status != 200:
                raise RuntimeError(f"HTTP {resp.status}")
            return await resp.json(content_type=None)

    def _jellyfin_auth(self) -> dict:
        # Jellyfin 12 answers 401 to the legacy X-Emby-Token header and to ?api_key=.
        return {"Authorization": f'MediaBrowser Token="{self.jellyfin_key}"'}

    def jellyfin_params(self, kind: str | None, limit: int, **extra: str) -> dict:
        types = ",".join(_KINDS[k] for k in (kind or "").split(",") if k in _KINDS)
        params = {"Recursive": "true", "Limit": str(limit), "Fields": "ProductionYear", **extra}
        params["IncludeItemTypes"] = types or ",".join(sorted(set(",".join(_KINDS.values()).split(","))))
        return params

    async def _jellyfin_items(self, kind: str | None, limit: int, **extra: str) -> str:
        data = await self._get(f"{self.jellyfin_url}/Items", self._jellyfin_auth(),
                               params=self.jellyfin_params(kind, limit, **extra))
        items = data.get("Items") or []
        if not items:
            return "Nothing found."
        return _clip("\n".join(jellyfin_line(i) for i in items))

    async def _jellyfin_sessions(self) -> str:
        sessions = await self._get(f"{self.jellyfin_url}/Sessions", self._jellyfin_auth())
        lines = [
            f"{jellyfin_line(s['NowPlayingItem'])} · {s.get('DeviceName', '?')}"
            + (" (paused)" if (s.get("PlayState") or {}).get("IsPaused") else "")
            for s in sessions
            if s.get("NowPlayingItem")
        ]
        return "\n".join(lines) or "Nothing is playing."

    async def _photo_search(self, args: dict[str, Any], limit: int) -> str:
        body: dict[str, Any] = {"query": args.get("query", ""), "size": limit}
        if args.get("after"):
            body["takenAfter"] = f"{args['after'][:10]}T00:00:00.000Z"
        if args.get("before"):
            body["takenBefore"] = f"{args['before'][:10]}T23:59:59.999Z"
        data = await self._get(f"{self.immich_url}/api/search/smart", {"x-api-key": self.immich_key}, body=body)
        assets = ((data.get("assets") or {}).get("items")) or []
        if not assets:
            return "No photos found."
        return _clip("\n".join(immich_line(a, self.immich_url) for a in assets[:limit]))

    async def _photo_albums(self) -> str:
        albums = await self._get(f"{self.immich_url}/api/albums", {"x-api-key": self.immich_key})
        if not albums:
            return "No albums."
        return _clip("\n".join(
            f"- {a.get('albumName', '?')} · {a.get('assetCount', 0)} items · "
            f"{str(a.get('startDate') or '')[:10]} to {str(a.get('endDate') or '')[:10]}"
            for a in albums
        ))
