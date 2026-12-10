"""Household ledger tools over the Firefly III API: read accounts, transactions and spending, and
record a new transaction. Same interface as `tools.Toolbox`. Nothing here edits or deletes.
"""

from __future__ import annotations

import datetime as dt
import logging
import re
from typing import Any

import aiohttp

from tools import _clip, _fn

_LOG = logging.getLogger("mneme.finance")
_TIMEOUT = aiohttp.ClientTimeout(total=30)
_S = {"type": "string"}
_DATE = {"type": "string", "description": "ISO date, e.g. 2026-12-10."}
_KINDS = {"withdrawal", "deposit", "transfer"}


def parse_amount(value: Any) -> str:
    """'12,50 €' -> '12.50'. Positive only; the kind says which way the money goes."""
    text = re.sub(r"[^\d,.\-]", "", str(value))
    if "," in text and "." in text:
        text = text.replace(".", "").replace(",", ".") if text.rfind(",") > text.rfind(".") else text.replace(",", "")
    else:
        text = text.replace(",", ".")
    amount = float(text)
    if amount <= 0:
        raise ValueError("the amount must be positive")
    return f"{amount:.2f}"


def split_line(t: dict) -> str:
    amount = float(t.get("amount") or 0)
    sign = {"withdrawal": "-", "deposit": "+"}.get(t.get("type", ""), "")
    parts = [str(t.get("date", ""))[:10], f"{sign}{amount:.2f} {t.get('currency_code', '')}".strip(),
             t.get("description") or "?", f"{t.get('source_name', '?')} → {t.get('destination_name', '?')}"]
    if t.get("category_name"):
        parts.append(t["category_name"])
    return "- " + " · ".join(parts)


class FinanceTools:
    def __init__(self, *, url: str = "", token: str = "", host_header: str = "", session_factory=None) -> None:
        self.url, self.token, self.host_header = url.rstrip("/"), token, host_header
        self._session_factory = session_factory

    def schemas(self) -> list[dict]:
        if not (self.url and self.token):
            return []
        return [
            _fn("finance_accounts", "The household's bank and cash accounts in Firefly III with their balances.", {}, []),
            _fn("finance_transactions", "List transactions between two dates, optionally filtered by a search "
                "(Firefly search syntax, e.g. 'Rewe' or 'category:Lebensmittel').",
                {"start": _DATE, "end": _DATE, "query": _S, "limit": {"type": "integer", "description": "1-100, default 30."}},
                ["start", "end"]),
            _fn("finance_spending", "Income, spending and spending per category between two dates.",
                {"start": _DATE, "end": _DATE}, ["start", "end"]),
            _fn("finance_record", "Record a new transaction. withdrawal: money leaves an account to a payee; "
                "deposit: money arrives from a payer; transfer: between two own accounts. "
                "Amount is positive. Account defaults to the first asset account.",
                {"kind": {"type": "string", "enum": sorted(_KINDS)}, "amount": _S, "description": _S,
                 "date": _DATE, "account": {"type": "string", "description": "Own account name."},
                 "counterparty": {"type": "string", "description": "Payee, payer, or the other own account."},
                 "category": _S, "tags": {"type": "array", "items": _S}},
                ["kind", "amount", "description"]),
        ]

    def owns(self, name: str) -> bool:
        return name in {s["function"]["name"] for s in self.schemas()}

    async def call(self, name: str, args: dict[str, Any], *, source: str = "") -> str:
        try:
            if name == "finance_accounts":
                return await self._accounts()
            if name == "finance_transactions":
                return await self._transactions(args)
            if name == "finance_spending":
                return await self._spending(args)
            if name == "finance_record":
                return await self._record(args)
        except Exception as err:  # noqa: BLE001 - a tool must not kill the turn
            _LOG.exception("tool %s failed", name)
            return f"The tool failed: {type(err).__name__}: {err}"
        return f"Unknown tool {name}."

    def _headers(self) -> dict:
        h = {"Authorization": f"Bearer {self.token}", "Accept": "application/json"}
        if self.host_header:
            h["Host"] = self.host_header
        return h

    async def _req(self, method: str, path: str, *, params: dict | None = None, body: dict | None = None) -> Any:
        session = self._session_factory()
        req = session.post(f"{self.url}{path}", headers=self._headers(), json=body, timeout=_TIMEOUT) if method == "POST" \
            else session.get(f"{self.url}{path}", headers=self._headers(), params=params, timeout=_TIMEOUT)
        async with req as resp:
            data = await resp.json(content_type=None)
            if resp.status in (401, 403):
                raise RuntimeError(f"Firefly refused the access token (HTTP {resp.status})")
            if resp.status == 422:
                raise ValueError((data or {}).get("message") or "Firefly rejected the transaction")
            if resp.status != 200:
                raise RuntimeError(f"HTTP {resp.status}")
            return data

    async def _asset_accounts(self) -> list[dict]:
        data = await self._req("GET", "/api/v1/accounts", params={"type": "asset", "limit": "50"})
        return [a["attributes"] | {"id": a["id"]} for a in data.get("data") or [] if a["attributes"].get("active", True)]

    async def _accounts(self) -> str:
        accounts = await self._asset_accounts()
        return "\n".join(f"- {a['name']} · {float(a.get('current_balance') or 0):.2f} {a.get('currency_code', '')}"
                         for a in accounts) or "No accounts yet."

    async def _transactions(self, args: dict[str, Any]) -> str:
        limit = str(max(1, min(int(args.get("limit") or 30), 100)))
        start, end = str(dt.date.fromisoformat(args["start"])), str(dt.date.fromisoformat(args["end"]))
        if args.get("query"):
            data = await self._req("GET", "/api/v1/search/transactions", params={
                "query": f"{args['query']} date_after:{start} date_before:{end}", "limit": limit})
        else:
            data = await self._req("GET", "/api/v1/transactions", params={"start": start, "end": end, "limit": limit})
        lines = [split_line(t) for g in data.get("data") or [] for t in g["attributes"].get("transactions") or []]
        return _clip("\n".join(lines)) or "No transactions."

    async def _spending(self, args: dict[str, Any]) -> str:
        p = {"start": str(dt.date.fromisoformat(args["start"])), "end": str(dt.date.fromisoformat(args["end"]))}
        summary = await self._req("GET", "/api/v1/summary/basic", params=p)
        lines = [f"{v.get('title', k)}: {v.get('value_parsed', v.get('monetary_value'))}"
                 for k, v in (summary or {}).items() if k.split("-")[0] in ("balance", "spent", "earned")]
        cats = await self._req("GET", "/api/v1/insight/expense/category", params=p)
        cats = sorted(cats or [], key=lambda c: float(c.get("difference_float") or 0))
        lines += [f"- {c.get('name') or '(ohne Kategorie)'}: {float(c.get('difference_float') or 0):.2f} {c.get('currency_code', '')}"
                  for c in cats]
        return _clip("\n".join(lines)) or "Nothing in that period."

    async def _record(self, args: dict[str, Any]) -> str:
        kind = args.get("kind")
        if kind not in _KINDS:
            raise ValueError(f"kind must be one of {sorted(_KINDS)}")
        amount = parse_amount(args.get("amount"))
        description = " ".join(str(args.get("description") or "").split())
        if not description:
            raise ValueError("a description is required")
        account = args.get("account")
        if not account:
            accounts = await self._asset_accounts()
            if not accounts:
                raise LookupError("no asset account exists in Firefly yet")
            account = accounts[0]["name"]
        other = args.get("counterparty") or ("(Bar/unbekannt)" if kind != "transfer" else None)
        if other is None:
            raise ValueError("a transfer needs the other account as counterparty")
        source, dest = (other, account) if kind == "deposit" else (account, other)
        split = {"type": kind, "date": str(dt.date.fromisoformat(args.get("date") or str(dt.date.today()))),
                 "amount": amount, "description": description, "source_name": source, "destination_name": dest}
        if args.get("category"):
            split["category_name"] = args["category"]
        if args.get("tags"):
            split["tags"] = [str(t) for t in args["tags"]]
        await self._req("POST", "/api/v1/transactions",
                        body={"error_if_duplicate_hash": True, "apply_rules": True, "transactions": [split]})
        return f"Recorded: {split_line(split)[2:]}."
