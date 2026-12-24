"""Corrections to the paper archive's metadata: title, sender, type, date, tags. MCP only (Hermes).

The local model sorts every upload by itself (paperless.nix, "THE ARCHIVE SORTS ITSELF") and gets
some wrong: a passport filed under its scanner's brand as correspondent, a worksheet as a manual.
These tools let a person say so in chat. Same interface as `tools.Toolbox`.

WHAT THEY CANNOT DO, by construction on both sides:

  * No delete, no upload, no content edit: the account holds `change_document` and
    `add_correspondent` beside its `view_*` permissions, nothing else (paperless.nix).
  * No new tags and no new document types. Both lists were curated by hand; a tool that may add
    to them is the tag sprawl the AI workflow was split into three actions to stop. A new
    correspondent needs `new_correspondent: true`, because a new sender is a real thing.
  * Never an ACCESS tag (`protected_tags`, every `documents.tag` some principal is limited to).
    Adding `Familie` would hand a document to the family agent; removing it would take one away.
    Who may read what is a decision a person makes in the web UI, not one a chat talks a model
    into, so the tool refuses either direction and says so.
"""

from __future__ import annotations

import datetime as dt
import logging
from typing import Any

import aiohttp

from tools import _clip, _fn

_LOG = logging.getLogger("mneme.documents_write")
_TIMEOUT = aiohttp.ClientTimeout(total=30)
_S = {"type": "string"}
_NAMES = {"type": "array", "items": _S}


class DocumentEditTools:
    def __init__(self, *, url: str = "", token: str = "", protected_tags: tuple[str, ...] = (),
                 session_factory=None) -> None:
        self.url, self.token = url.rstrip("/"), token
        self.protected = {t.strip().casefold() for t in protected_tags if t.strip()}
        self._session_factory = session_factory

    def schemas(self) -> list[dict]:
        if not (self.url and self.token):
            return []
        return [
            _fn("document_vocabulary",
                "The paper archive's document types, tags and correspondents, the only names "
                "document_update accepts. Read it before correcting a document.", {}, []),
            _fn("document_update",
                "Correct one document's metadata, ONLY when the person asks for a correction. Give "
                "just the fields to change; with none it shows the current values. Types and tags "
                "must already exist (see document_vocabulary); a correspondent that does not exist "
                "needs new_correspondent=true. Access tags (who may read a document) cannot be "
                "changed here. Tell the person what you changed.",
                {"document_id": {"type": "integer", "description": "The id from document_search."},
                 "title": _S,
                 "correspondent": {"type": "string", "description": "Sender or issuer; empty string clears it."},
                 "new_correspondent": {"type": "boolean", "description": "Create the correspondent if it does not exist."},
                 "document_type": _S,
                 "created": {"type": "string", "description": "The date on the document, ISO, e.g. 2026-03-01."},
                 "add_tags": _NAMES, "remove_tags": _NAMES},
                ["document_id"]),
        ]

    def owns(self, name: str) -> bool:
        return name in {s["function"]["name"] for s in self.schemas()}

    async def call(self, name: str, args: dict[str, Any], *, source: str = "") -> str:
        try:
            if name == "document_vocabulary":
                return await self._vocabulary()
            if name == "document_update":
                return await self._update(args, source)
        except (LookupError, ValueError, PermissionError) as err:
            return f"Refused: {err}"
        except Exception as err:  # noqa: BLE001 - a tool must not kill the turn
            _LOG.exception("tool %s failed", name)
            return f"The tool failed: {type(err).__name__}: {err}"
        return f"Unknown tool {name}."

    # ── HTTP ────────────────────────────────────────────────────────────────
    async def _req(self, method: str, path: str, *, params: dict | None = None, body: dict | None = None) -> Any:
        session = self._session_factory()
        headers = {"Authorization": f"Token {self.token}", "Accept": "application/json"}
        url = f"{self.url}{path}"
        if method == "GET":
            req = session.get(url, headers=headers, params=params, timeout=_TIMEOUT)
        elif method == "PATCH":
            req = session.patch(url, headers=headers, json=body, timeout=_TIMEOUT)
        else:
            req = session.post(url, headers=headers, json=body, timeout=_TIMEOUT)
        async with req as resp:
            data = await resp.json(content_type=None)
            if resp.status == 404:
                raise LookupError("there is no such document")
            if resp.status in (401, 403):
                raise RuntimeError(f"the document archive refused the change (HTTP {resp.status}); "
                                   "paperless-provision grants change_document to mneme's account")
            if resp.status == 400:
                raise ValueError(f"the archive rejected it: {data}")
            if resp.status not in (200, 201):
                raise RuntimeError(f"document archive returned HTTP {resp.status}")
            return data

    async def _all(self, kind: str) -> dict[int, str]:
        data = await self._req("GET", f"/api/{kind}/", params={"page_size": "1000"})
        return {int(r["id"]): str(r.get("name", "")) for r in data.get("results") or []}

    @staticmethod
    def _find(names: dict[int, str], wanted: str) -> int | None:
        hits = [i for i, n in names.items() if n.casefold() == wanted.strip().casefold()]
        return hits[0] if hits else None

    # ── tools ───────────────────────────────────────────────────────────────
    async def _vocabulary(self) -> str:
        types, tags, corr = await self._all("document_types"), await self._all("tags"), await self._all("correspondents")
        shown = sorted(n for n in tags.values() if n.casefold() not in self.protected)
        return _clip("\n".join([
            "Document types: " + ", ".join(sorted(types.values())),
            "Tags: " + ", ".join(shown),
            "Correspondents: " + ", ".join(sorted(corr.values())),
        ]))

    def _describe(self, doc: dict, types: dict, tags: dict, corr: dict) -> str:
        return " · ".join([
            f"[id {doc.get('id')}] {doc.get('title') or '(untitled)'}",
            f"from {corr.get(doc.get('correspondent'), '—')}",
            f"type {types.get(doc.get('document_type'), '—')}",
            f"dated {str(doc.get('created') or '—')[:10]}",
            "tags " + (", ".join(sorted(tags.get(t, str(t)) for t in doc.get("tags") or [])) or "—"),
        ])

    async def _update(self, args: dict[str, Any], source: str) -> str:
        doc_id = int(args.get("document_id") or 0)
        if doc_id <= 0:
            raise ValueError("give a document id from document_search")
        doc = await self._req("GET", f"/api/documents/{doc_id}/")
        types, tags, corr = await self._all("document_types"), await self._all("tags"), await self._all("correspondents")
        patch: dict[str, Any] = {}

        if args.get("title") is not None:
            title = " ".join(str(args["title"]).split())
            if not title:
                raise ValueError("a title cannot be empty")
            patch["title"] = title[:128]

        if args.get("correspondent") is not None:
            name = " ".join(str(args["correspondent"]).split())
            if not name:
                patch["correspondent"] = None
            elif (cid := self._find(corr, name)) is not None:
                patch["correspondent"] = cid
            elif args.get("new_correspondent"):
                made = await self._req("POST", "/api/correspondents/",
                                       body={"name": name[:128], "matching_algorithm": 0})
                corr[int(made["id"])] = made.get("name", name)
                patch["correspondent"] = int(made["id"])
            else:
                raise LookupError(f"no correspondent is called {name!r}; check document_vocabulary, "
                                  "or set new_correspondent=true if it really is a new sender")

        if args.get("document_type") is not None:
            tid = self._find(types, str(args["document_type"]))
            if tid is None:
                raise LookupError(f"no document type is called {args['document_type']!r}; the types are: "
                                  + ", ".join(sorted(types.values())))
            patch["document_type"] = tid

        if args.get("created") is not None:
            patch["created"] = str(dt.date.fromisoformat(str(args["created"]).strip()[:10]))

        add, remove = list(args.get("add_tags") or []), list(args.get("remove_tags") or [])
        if add or remove:
            current = set(doc.get("tags") or [])
            for name in add + remove:
                if str(name).strip().casefold() in self.protected:
                    raise PermissionError(f"{name!r} decides who may read a document and is set in "
                                          "the archive's web interface, not here")
            missing = [n for n in add + remove if self._find(tags, str(n)) is None]
            if missing:
                raise LookupError(f"no tag is called {', '.join(map(repr, missing))}; new tags are not "
                                  "made here. The tags are: " + ", ".join(sorted(
                                      n for n in tags.values() if n.casefold() not in self.protected)))
            new = (current | {self._find(tags, str(n)) for n in add}) - {self._find(tags, str(n)) for n in remove}
            if new != current:
                patch["tags"] = sorted(new)

        before = self._describe(doc, types, tags, corr)
        if not patch:
            return "Nothing changed. Now: " + before
        after_doc = await self._req("PATCH", f"/api/documents/{doc_id}/", body=patch)
        after = self._describe({**doc, **patch, **(after_doc or {})}, types, tags, corr)
        _LOG.info("document %s corrected via %s: %s", doc_id, source or "?", sorted(patch))
        return f"Changed {', '.join(sorted(patch))}.\nBefore: {before}\nAfter:  {after}"
