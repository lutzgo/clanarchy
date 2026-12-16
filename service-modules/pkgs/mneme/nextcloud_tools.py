"""Nextcloud Notes and Files tools, with the calendar tools' login: list, read, add and append to
notes; search files and read text files. Same interface as `tools.Toolbox`.

Nothing here edits or deletes. A note is only ever created or APPENDED to, and an append carries
the note's etag (If-Match), so a change made on a phone in the meantime is refused rather than
overwritten. Files are read-only, text only, and capped in size. `host_header` lets the client
reach the server on a link address while presenting the name it expects.
"""

from __future__ import annotations

import logging
import urllib.parse
from typing import Any

import aiohttp

from tools import _clip, _fn

_LOG = logging.getLogger("mneme.nextcloud")
_TIMEOUT = aiohttp.ClientTimeout(total=30)
_S = {"type": "string"}
_ID = {"type": "integer", "description": "Note id, from notes_list."}
NOTES = "/index.php/apps/notes/api/v1/notes"
FILE_SEARCH = "/ocs/v2.php/search/providers/files/search"
MAX_FILE_BYTES = 200_000
_TEXT_TYPES = ("text/", "application/json", "application/xml", "application/x-yaml", "application/yaml")


def base_from_dav(url: str) -> str:
    """The server root from a CalDAV URL: http://h/remote.php/dav/ -> http://h."""
    url = url.rstrip("/")
    cut = url.find("/remote.php/")
    return url[:cut] if cut >= 0 else url


def note_line(n: dict) -> str:
    cat = f" · {n['category']}" if n.get("category") else ""
    return f"- {n.get('title') or '(untitled)'}{cat} · id {n.get('id')}"


class NextcloudTools:
    def __init__(self, *, url: str = "", user: str = "", password: str = "", host_header: str = "",
                 session_factory=None) -> None:
        self.url, self.user, self.password = base_from_dav(url) if url else "", user, password
        self.host_header = host_header
        self._session_factory = session_factory

    def schemas(self) -> list[dict]:
        if not (self.url and self.user and self.password):
            return []
        return [
            _fn("notes_list", "List the Nextcloud notes (title, category, id), optionally only those whose "
                "title or text contains a search term, or in one category.",
                {"query": _S, "category": _S}, []),
            _fn("notes_read", "Read one Nextcloud note in full.", {"id": _ID}, ["id"]),
            _fn("notes_add", "Create a new Nextcloud note. The first line of the text becomes its title "
                "unless a title is given.", {"title": _S, "text": _S, "category": _S}, ["text"]),
            _fn("notes_append", "Append text to the end of an existing Nextcloud note (e.g. a shopping "
                "list). Never replaces what is there.", {"id": _ID, "text": _S}, ["id", "text"]),
            _fn("files_search", "Search the Nextcloud files by name. Returns paths for files_read.",
                {"query": _S}, ["query"]),
            _fn("files_read", "Read a text file from Nextcloud by its path (from files_search), e.g. "
                "'Documents/Liste.md'. Text files only, up to 200 KB.", {"path": _S}, ["path"]),
        ]

    def owns(self, name: str) -> bool:
        return name in {s["function"]["name"] for s in self.schemas()}

    async def call(self, name: str, args: dict[str, Any], *, source: str = "") -> str:
        try:
            if name == "notes_list":
                return await self._notes_list(args)
            if name == "notes_read":
                n = await self._json("GET", f"{NOTES}/{int(args['id'])}")
                return _clip(f"{n.get('title')}{' · ' + n['category'] if n.get('category') else ''}\n\n"
                             f"{n.get('content', '')}")
            if name == "notes_add":
                return await self._notes_add(args)
            if name == "notes_append":
                return await self._notes_append(args)
            if name == "files_search":
                return await self._files_search(args)
            if name == "files_read":
                return await self._files_read(args)
        except Exception as err:  # noqa: BLE001 - a tool must not kill the turn
            _LOG.exception("tool %s failed", name)
            return f"The tool failed: {type(err).__name__}: {err}"
        return f"Unknown tool {name}."

    # ── HTTP ──────────────────────────────────────────────────────────────────

    def _headers(self, extra: dict | None = None) -> dict:
        h = {"Accept": "application/json", "OCS-APIRequest": "true"}
        if self.host_header:
            h["Host"] = self.host_header
        return h | (extra or {})

    def _request(self, method: str, path: str, *, params=None, body=None, headers=None):
        return self._session_factory().request(
            method, f"{self.url}{path}", params=params, json=body, headers=self._headers(headers),
            auth=aiohttp.BasicAuth(self.user, self.password), timeout=_TIMEOUT)

    @staticmethod
    def _check(status: int) -> None:
        if status in (401, 403):
            raise RuntimeError(f"Nextcloud refused the app password (HTTP {status})")
        if status == 404:
            raise LookupError("not found")
        if status == 412:
            raise RuntimeError("the note changed meanwhile; read it again and retry")
        if status >= 300:
            raise RuntimeError(f"HTTP {status}")

    async def _json(self, method: str, path: str, **kw) -> Any:
        async with self._request(method, path, **kw) as resp:
            self._check(resp.status)
            return await resp.json(content_type=None)

    # ── Notes ─────────────────────────────────────────────────────────────────

    async def _notes_list(self, args: dict[str, Any]) -> str:
        notes = await self._json("GET", NOTES)
        q, cat = (args.get("query") or "").lower(), (args.get("category") or "").lower()
        hits = [n for n in notes or []
                if (not q or q in (n.get("title") or "").lower() or q in (n.get("content") or "").lower())
                and (not cat or cat == (n.get("category") or "").lower())]
        hits.sort(key=lambda n: -int(n.get("modified") or 0))
        return _clip("\n".join(note_line(n) for n in hits)) or "No notes found."

    async def _notes_add(self, args: dict[str, Any]) -> str:
        text = str(args.get("text") or "").strip()
        if not text:
            return "Refused: the note would be empty."
        body = {"content": text}
        if args.get("title"):
            body["title"] = str(args["title"])
        if args.get("category"):
            body["category"] = str(args["category"])
        n = await self._json("POST", NOTES, body=body)
        return f"Note created: {n.get('title')} (id {n.get('id')})."

    async def _notes_append(self, args: dict[str, Any]) -> str:
        text = str(args.get("text") or "").strip()
        if not text:
            return "Refused: nothing to append."
        nid = int(args["id"])
        n = await self._json("GET", f"{NOTES}/{nid}")
        if n.get("readonly"):
            return "Refused: that note is read-only."
        content = (n.get("content") or "").rstrip("\n")
        await self._json("PUT", f"{NOTES}/{nid}", body={"content": f"{content}\n{text}\n" if content else f"{text}\n"},
                         headers={"If-Match": f'"{n.get("etag", "")}"'})
        return f"Appended to {n.get('title')}."

    # ── Files ─────────────────────────────────────────────────────────────────

    async def _files_search(self, args: dict[str, Any]) -> str:
        term = str(args.get("query") or "").strip()
        if not term:
            return "Refused: empty search."
        data = await self._json("GET", FILE_SEARCH, params={"term": term, "limit": "20"})
        entries = (((data or {}).get("ocs") or {}).get("data") or {}).get("entries") or []
        lines = []
        for e in entries:
            path = ((e.get("attributes") or {}).get("path") or "").lstrip("/")
            lines.append(f"- {e.get('title')} · {path or e.get('subline', '')}")
        return _clip("\n".join(lines)) or "No files found."

    async def _files_read(self, args: dict[str, Any]) -> str:
        path = str(args.get("path") or "").strip().lstrip("/")
        if not path or ".." in path.split("/"):
            return "Refused: give a path inside the files, without '..'."
        dav = f"/remote.php/dav/files/{urllib.parse.quote(self.user)}/{urllib.parse.quote(path)}"
        async with self._request("GET", dav) as resp:
            self._check(resp.status)
            ctype = (resp.headers.get("Content-Type") or "").lower()
            if not ctype.startswith(_TEXT_TYPES):
                return f"Refused: {path} is not a text file ({ctype or 'unknown type'})."
            size = int(resp.headers.get("Content-Length") or 0)
            if size > MAX_FILE_BYTES:
                return f"Refused: {path} is {size // 1000} KB; the limit is {MAX_FILE_BYTES // 1000} KB."
            raw = await resp.content.read(MAX_FILE_BYTES + 1)
        if len(raw) > MAX_FILE_BYTES:
            return f"Refused: {path} is larger than {MAX_FILE_BYTES // 1000} KB."
        return _clip(raw.decode("utf-8", errors="replace")) or "(empty file)"
