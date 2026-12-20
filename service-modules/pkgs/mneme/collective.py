"""Shared household memory: one Nextcloud Collective, read and written over WebDAV.

The private wiki (memory.py) is one principal's; the Collective is the household's, and every
member reads it in the Collectives app as ordinary pages. mneme reaches it with the principal's
own Nextcloud login, so Nextcloud's own permissions apply and the file's history shows who wrote.

WHERE THE PAGES ARE. Collectives mounts each collective into every member's files under a folder
that is per user and localized (`/.Collectives`, `/.Kollektive`). That path is never guessed: it
is read from the app's own page listing (`collectivePath`), and a collective that cannot be found
is an error, not an empty memory.

WRITES. A page is replaced only with the etag it was read with (If-Match) and created only if it
is absent (If-None-Match: *), so an edit made in the browser meanwhile is refused, never
overwritten. Nothing is ever deleted. `inbox_only` limits every write to an append to `Inbox.md`:
the family agent may leave a note for the household but not rewrite what the household wrote.

Pages are `X.md` or one level down, `X/Y.md`; the Collectives app keeps a page with subpages as
`X/Readme.md`, so writing `X/Y.md` first turns `X.md` into `X/Readme.md` the way the app does.
"""

from __future__ import annotations

import logging
import re
import time
import urllib.parse
from typing import Any

import aiohttp

from memory import today
from nextcloud_tools import base_from_dav
from tools import _clip, _fn

_LOG = logging.getLogger("mneme.collective")
_TIMEOUT = aiohttp.ClientTimeout(total=30)
_S = {"type": "string"}
API = "/ocs/v2.php/apps/collectives/api/v1.0/collectives"
INBOX = "Inbox.md"
MAX_PAGE_BYTES = 200_000
INDEX_TTL = 60.0
MAX_SEARCH_PAGES = 60
_SEGMENT = re.compile(r"^[^/\\.][^/\\]*$")


class CollectiveError(Exception):
    """A refusal or a misconfiguration, phrased for the model."""


def page_path(rel: str) -> str:
    """Validate a page path: `X.md` or `X/Y.md`, no dot segments, no '..'."""
    rel = (rel or "").strip().strip("/")
    parts = rel.split("/")
    if not rel.endswith(".md") or len(parts) > 2 or not all(_SEGMENT.match(p) for p in parts):
        raise CollectiveError("a page path is 'Name.md' or 'Section/Name.md'")
    return rel


def _title(rel: str) -> str:
    name = rel.rsplit("/", 2)
    if name[-1] == "Readme.md":
        return name[-2] if len(name) > 1 else "Landing page"
    return name[-1][:-3]


class CollectiveTools:
    def __init__(self, *, url: str = "", user: str = "", password: str = "", host_header: str = "",
                 name: str = "", inbox_only: bool = False, session_factory=None,
                 clock=time.monotonic) -> None:
        self.url, self.user, self.password = base_from_dav(url) if url else "", user, password
        self.host_header, self.name, self.inbox_only = host_header, name, inbox_only
        self._session_factory, self._clock = session_factory, clock
        self._located: tuple[int, str] | None = None  # (collective id, mount path)
        self._index: tuple[float, list[tuple[str, str]]] | None = None

    # ── declaration ───────────────────────────────────────────────────────────

    def schemas(self) -> list[dict]:
        if not (self.url and self.user and self.password and self.name):
            return []
        out = [
            _fn("shared_memory_search", f"Search the household's shared memory (the Nextcloud collective "
                f"{self.name!r}, which every family member reads and edits) for pages containing words.",
                {"query": _S}, ["query"]),
            _fn("shared_memory_read", "Read one page of the shared memory by its path, e.g. 'Müll.md' or "
                "'Haushalt/Readme.md'.", {"path": _S}, ["path"]),
        ]
        if self.inbox_only:
            out.append(_fn("shared_memory_note", "Leave a dated note for the household on the shared "
                           "memory's Inbox page. You cannot change other pages; a person sorts the inbox.",
                           {"line": _S}, ["line"]))
            return out
        out += [
            _fn("shared_memory_write", "Create or replace a page of the shared memory, for facts the "
                "whole household shares (routines, contacts, appliances, plans). Private facts about one "
                "person go to memory_write instead. People read these pages, so write plain Markdown.",
                {"path": {"type": "string", "description": "'Name.md' or 'Section/Name.md'"},
                 "content": {"type": "string", "description": "The whole page, Markdown."}},
                ["path", "content"]),
            _fn("shared_memory_append", "Add one dated line to the end of a shared memory page (created "
                "if absent). Prefer this over rewriting a page that people also edit.",
                {"path": _S, "line": _S}, ["path", "line"]),
        ]
        return out

    def owns(self, name: str) -> bool:
        return name in {s["function"]["name"] for s in self.schemas()}

    async def call(self, name: str, args: dict[str, Any], *, source: str = "") -> str:
        try:
            if name == "shared_memory_search":
                return await self._search(str(args.get("query") or ""))
            if name == "shared_memory_read":
                body, _ = await self._get(page_path(str(args.get("path") or "")))
                return _clip(body) or "(empty page)"
            if name == "shared_memory_note":
                return await self._append(INBOX, str(args.get("line") or ""))
            if name == "shared_memory_write":
                return await self._write(str(args.get("path") or ""), str(args.get("content") or ""))
            if name == "shared_memory_append":
                return await self._append(str(args.get("path") or ""), str(args.get("line") or ""))
        except CollectiveError as err:
            return f"Refused: {err}"
        except Exception as err:  # noqa: BLE001 - a tool must not kill the turn
            _LOG.exception("tool %s failed", name)
            return f"The tool failed: {type(err).__name__}: {err}"
        return f"Unknown tool {name}."

    # ── context injection ─────────────────────────────────────────────────────

    async def index_text(self) -> str:
        """The page list for the prompt, cached for a minute; '' if the collective is unreachable."""
        try:
            pages = await self._pages()
        except Exception as err:  # noqa: BLE001 - context must not kill the turn
            _LOG.warning("shared memory index unavailable: %s", err)
            return ""
        return "\n".join(f"- `{rel}` — {title}" for rel, title in pages)

    # ── HTTP ──────────────────────────────────────────────────────────────────

    def _request(self, method: str, path: str, *, data=None, headers=None):
        h = {"Accept": "application/json", "OCS-APIRequest": "true"}
        if self.host_header:
            h["Host"] = self.host_header
        return self._session_factory().request(
            method, f"{self.url}{path}", data=data, headers=h | (headers or {}),
            auth=aiohttp.BasicAuth(self.user, self.password), timeout=_TIMEOUT)

    async def _ocs(self, path: str) -> Any:
        async with self._request("GET", path) as resp:
            if resp.status in (401, 403):
                raise RuntimeError(f"Nextcloud refused the app password (HTTP {resp.status})")
            if resp.status >= 300:
                raise RuntimeError(f"Collectives API: HTTP {resp.status}")
            return ((await resp.json(content_type=None)) or {}).get("ocs", {}).get("data") or {}

    async def _locate(self) -> tuple[int, str]:
        if self._located is None:
            data = await self._ocs(API)
            match = [c for c in data.get("collectives") or [] if c.get("name") == self.name]
            if not match:
                raise RuntimeError(f"{self.user} is not a member of a collective named {self.name!r}")
            cid = int(match[0]["id"])
            pages = (await self._ocs(f"{API}/{cid}/pages")).get("pages") or []
            mount = next((p.get("collectivePath") for p in pages if p.get("collectivePath")), "")
            if not mount:
                raise RuntimeError(f"Collectives gave no folder for {self.name!r}")
            self._located = (cid, mount.strip("/"))
        return self._located

    async def _pages(self) -> list[tuple[str, str]]:
        if self._index and self._clock() - self._index[0] < INDEX_TTL:
            return self._index[1]
        cid, _ = await self._locate()
        pages = (await self._ocs(f"{API}/{cid}/pages")).get("pages") or []
        out = []
        for p in pages:
            if p.get("trashTimestamp"):
                continue
            # Measured on 4.8.0: `filePath` is the page's folder ('' at the top), `fileName` the
            # file in it; `filePathString` is the folder's parent and of no use here.
            rel = "/".join(x for x in (p.get("filePath") or "", p.get("fileName") or "") if x)
            if rel:
                out.append((rel, p.get("title") or _title(rel)))
        out.sort()
        self._index = (self._clock(), out)
        return out

    async def _dav(self, rel: str) -> str:
        _, mount = await self._locate()
        return (f"/remote.php/dav/files/{urllib.parse.quote(self.user)}/"
                f"{urllib.parse.quote(mount)}/{urllib.parse.quote(rel)}")

    async def _get(self, rel: str) -> tuple[str, str | None]:
        """(text, etag); ('', None) if the page does not exist."""
        async with self._request("GET", await self._dav(rel)) as resp:
            if resp.status == 404:
                return "", None
            if resp.status >= 300:
                raise RuntimeError(f"WebDAV GET: HTTP {resp.status}")
            raw = await resp.content.read(MAX_PAGE_BYTES + 1)
            etag = resp.headers.get("ETag") or resp.headers.get("OC-ETag")
        if len(raw) > MAX_PAGE_BYTES:
            raise CollectiveError(f"{rel} is larger than {MAX_PAGE_BYTES // 1000} KB")
        if not etag:
            raise RuntimeError("WebDAV gave no ETag, so a safe replace is impossible")
        return raw.decode("utf-8", errors="replace"), etag

    async def _put(self, rel: str, text: str, etag: str | None) -> None:
        cond = {"If-Match": etag} if etag else {"If-None-Match": "*"}
        async with self._request("PUT", await self._dav(rel), data=text.encode(),
                                 headers=cond | {"Content-Type": "text/markdown; charset=utf-8"}) as resp:
            if resp.status == 412:
                raise CollectiveError(f"{rel} changed meanwhile; read it again and retry")
            if resp.status >= 300:
                raise RuntimeError(f"WebDAV PUT: HTTP {resp.status}")
        self._index = None

    async def _ensure_section(self, section: str) -> None:
        """`X/Y.md` needs folder X with X/Readme.md, as the Collectives app makes it."""
        async with self._request("MKCOL", await self._dav(section)) as resp:
            if resp.status not in (201, 405):  # 405: exists
                raise RuntimeError(f"WebDAV MKCOL: HTTP {resp.status}")
        readme = f"{section}/Readme.md"
        if (await self._get(readme))[1]:
            return
        old, etag = await self._get(f"{section}.md")
        if etag:
            dest = f"{self.url}{await self._dav(readme)}"
            async with self._request("MOVE", await self._dav(f"{section}.md"),
                                     headers={"Destination": dest, "Overwrite": "F", "If-Match": etag}) as resp:
                if resp.status >= 300:
                    raise RuntimeError(f"WebDAV MOVE: HTTP {resp.status}")
        else:
            await self._put(readme, f"# {section}\n", None)

    async def _write(self, rel: str, content: str) -> str:
        if self.inbox_only:
            raise CollectiveError("this agent may only leave notes on the Inbox page")
        rel = page_path(rel)
        if not content.strip():
            raise CollectiveError("the page would be empty")
        if "/" in rel:
            await self._ensure_section(rel.split("/")[0])
        _, etag = await self._get(rel)
        await self._put(rel, content.strip() + "\n", etag)
        return f"{'Replaced' if etag else 'Created'} shared page {rel}."

    async def _append(self, rel: str, line: str) -> str:
        rel = page_path(rel)
        if self.inbox_only and rel != INBOX:
            raise CollectiveError("this agent may only leave notes on the Inbox page")
        line = " ".join(line.split())
        if not line:
            raise CollectiveError("nothing to append")
        if "/" in rel:
            await self._ensure_section(rel.split("/")[0])
        body, etag = await self._get(rel)
        if not etag:
            body = f"# {_title(rel)}\n"
        await self._put(rel, f"{body.rstrip()}\n- [{today()}] {line}\n", etag)
        return f"Appended to shared page {rel}."

    # ── search ────────────────────────────────────────────────────────────────

    async def _search(self, query: str) -> str:
        terms = [t for t in query.lower().split() if len(t) > 1]
        if not terms:
            return "Refused: give words to look for."
        hits = []
        for rel, title in (await self._pages())[:MAX_SEARCH_PAGES]:
            body, _ = await self._get(rel)
            low = body.lower()
            score = sum(low.count(t) for t in terms) + 3 * sum(t in title.lower() for t in terms)
            if score:
                i = min((low.find(t) for t in terms if t in low), default=0)
                excerpt = " ".join(body[max(0, i - 80):i + 160].split())
                hits.append((score, rel, excerpt))
        hits.sort(key=lambda h: -h[0])
        return _clip("\n".join(f"- `{rel}` — {ex}" for _, rel, ex in hits[:8])) or \
            "Nothing in the shared memory matches that."
