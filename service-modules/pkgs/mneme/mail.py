"""Mail tools over IMAP: search, read, save a draft. Nothing here can send, move or delete.

Same interface as `tools.Toolbox` (`schemas`, `owns`, `call`). The IMAP connection is made
per call to `host` (a leg address) with TLS verified against `tls_name`.
"""

from __future__ import annotations

import asyncio
import email
import email.policy
import imaplib
import re
import socket
import ssl
import time
from email.message import EmailMessage
from email.utils import formataddr, getaddresses, make_msgid
from typing import Any

from tools import _clip, _fn

_S = {"type": "string"}
_I = {"type": "integer"}


class _IMAP(imaplib.IMAP4_SSL):
    """IMAP4_SSL that connects to an address but verifies the certificate for a name."""

    def __init__(self, host: str, port: int, tls_name: str, context: ssl.SSLContext):
        self._tls_name = tls_name
        super().__init__(host, port, ssl_context=context, timeout=30)

    def _create_socket(self, timeout):
        sock = socket.create_connection((self.host, self.port), timeout)
        return self.ssl_context.wrap_socket(sock, server_hostname=self._tls_name)


def _quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def search_criteria(query: str, unread: bool, since_days: int | None) -> list[str]:
    """IMAP SEARCH terms: every word must appear in sender, subject or body."""
    terms: list[str] = []
    for word in query.split():
        terms += ["OR", "OR", "FROM", _quote(word), "SUBJECT", _quote(word), "BODY", _quote(word)]
    if unread:
        terms.append("UNSEEN")
    if since_days:
        terms += ["SINCE", time.strftime("%d-%b-%Y", time.gmtime(time.time() - since_days * 86400))]
    return terms or ["ALL"]


def summary_line(uid: str, msg: email.message.Message) -> str:
    sender = ", ".join(n or a for n, a in getaddresses([msg.get("From", "")]))
    date = msg.get("Date", "")[:25]
    return f"- uid {uid} · {date} · {sender} · {msg.get('Subject', '(no subject)')}"


def body_text(msg: email.message.Message) -> str:
    part = msg.get_body(preferencelist=("plain", "html")) if hasattr(msg, "get_body") else None
    text = part.get_content() if part is not None else ""
    if part is not None and part.get_content_type() == "text/html":
        text = re.sub(r"<[^>]+>", " ", text)
    attachments = [p.get_filename() for p in msg.iter_attachments()] if hasattr(msg, "iter_attachments") else []
    tail = f"\n\nAttachments: {', '.join(a for a in attachments if a)}" if any(attachments) else ""
    return re.sub(r"\n{3,}", "\n\n", text).strip() + tail


def build_draft(sender: str, to: list[str], subject: str, body: str, in_reply_to: str = "") -> EmailMessage:
    msg = EmailMessage()
    msg["From"] = sender
    msg["To"] = ", ".join(to)
    msg["Subject"] = subject
    msg["Message-ID"] = make_msgid(domain=sender.rsplit("@", 1)[-1])
    if in_reply_to:
        msg["In-Reply-To"] = in_reply_to
        msg["References"] = in_reply_to
    msg.set_content(body)
    return msg


class MailTools:
    def __init__(
        self,
        *,
        host: str = "",
        port: int = 993,
        tls_name: str = "",
        user: str = "",
        password: str = "",
        sender_name: str = "",
        drafts: str = "Drafts",
        context: ssl.SSLContext | None = None,
    ) -> None:
        self.host, self.port, self.tls_name = host, port, tls_name or host
        self.user, self.password, self.drafts = user, password, drafts
        self.sender = formataddr((sender_name, user)) if sender_name else user
        self.context = context or ssl.create_default_context()

    def schemas(self) -> list[dict]:
        if not (self.host and self.user and self.password):
            return []
        return [
            _fn("mail_search", "Search the household mailbox (lutz). Every word must appear in sender, subject or body. "
                "Returns uid, date, sender and subject per message, newest first.",
                {"query": _S, "folder": {"type": "string", "description": "Default INBOX."},
                 "unread": {"type": "boolean"}, "since_days": _I, "limit": _I}, ["query"]),
            _fn("mail_read", "Read one message by uid (from mail_search): headers and text body.",
                {"uid": _S, "folder": _S}, ["uid"]),
            _fn("mail_draft", "Save a new message or a reply to the Drafts folder. It is NOT sent; "
                "the person sends it from their mail client. For a reply, pass the original's uid.",
                {"to": {"type": "array", "items": _S}, "subject": _S, "body": _S,
                 "reply_to_uid": _S, "folder": _S}, ["to", "subject", "body"]),
        ]

    def owns(self, name: str) -> bool:
        return name in {s["function"]["name"] for s in self.schemas()}

    async def call(self, name: str, args: dict[str, Any], *, source: str = "") -> str:
        try:
            return await asyncio.to_thread(self._call, name, args)
        except Exception as err:  # noqa: BLE001 - a tool must not kill the turn
            return f"The tool failed: {type(err).__name__}: {err}"

    def _connect(self) -> imaplib.IMAP4:
        imap = _IMAP(self.host, self.port, self.tls_name, self.context)
        imap.login(self.user, self.password)
        return imap

    def _call(self, name: str, args: dict[str, Any]) -> str:
        imap = self._connect()
        try:
            folder = args.get("folder") or "INBOX"
            if name == "mail_search":
                return self._search(imap, folder, args)
            if name == "mail_read":
                return self._read(imap, folder, str(args.get("uid", "")))
            if name == "mail_draft":
                return self._draft(imap, folder, args)
            return f"Unknown tool {name}."
        finally:
            try:
                imap.logout()
            except Exception:  # noqa: BLE001
                pass

    def _search(self, imap: imaplib.IMAP4, folder: str, args: dict[str, Any]) -> str:
        imap.select(_quote(folder), readonly=True)
        limit = max(1, min(int(args.get("limit") or 10), 30))
        crit = search_criteria(args.get("query", ""), bool(args.get("unread")), args.get("since_days"))
        typ, data = imap.uid("SEARCH", "CHARSET", "UTF-8", *crit)
        uids = (data[0] or b"").split()[-limit:][::-1]
        if not uids:
            return "No messages found."
        typ, data = imap.uid("FETCH", b",".join(uids), "(BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)])")
        heads = {}
        for item in data:
            if isinstance(item, tuple):
                uid = re.search(rb"UID (\d+)", item[0]).group(1).decode()
                heads[uid] = email.message_from_bytes(item[1], policy=email.policy.default)
        return _clip("\n".join(summary_line(u.decode(), heads[u.decode()]) for u in uids if u.decode() in heads))

    def _fetch(self, imap: imaplib.IMAP4, uid: str) -> email.message.Message | None:
        typ, data = imap.uid("FETCH", uid, "(BODY.PEEK[])")
        raw = next((i[1] for i in data if isinstance(i, tuple)), None)
        return email.message_from_bytes(raw, policy=email.policy.default) if raw else None

    def _read(self, imap: imaplib.IMAP4, folder: str, uid: str) -> str:
        imap.select(_quote(folder), readonly=True)
        msg = self._fetch(imap, uid) if uid.isdigit() else None
        if msg is None:
            return f"No message with uid {uid!r} in {folder}."
        head = "\n".join(f"{h}: {msg.get(h, '')}" for h in ("From", "To", "Cc", "Date", "Subject", "Message-ID") if msg.get(h))
        return _clip(f"{head}\n\n{body_text(msg)}")

    def _draft(self, imap: imaplib.IMAP4, folder: str, args: dict[str, Any]) -> str:
        to = [a for a in (args.get("to") or []) if "@" in a]
        if not to:
            return "Refused: no valid recipient."
        subject, in_reply_to = args.get("subject", ""), ""
        if args.get("reply_to_uid"):
            imap.select(_quote(folder), readonly=True)
            orig = self._fetch(imap, str(args["reply_to_uid"]))
            if orig is None:
                return f"No message with uid {args['reply_to_uid']!r} to reply to."
            in_reply_to = orig.get("Message-ID", "")
            if not subject.lower().startswith("re:"):
                subject = f"Re: {orig.get('Subject', '')}" if not subject else subject
        msg = build_draft(self.sender, to, subject, args.get("body", ""), in_reply_to)
        typ, _ = imap.append(_quote(self.drafts), r"(\Draft \Seen)", imaplib.Time2Internaldate(time.time()),
                             msg.as_bytes(policy=email.policy.SMTP))
        if typ != "OK":
            return f"The tool failed: the server refused the draft ({typ})."
        return f"Saved to {self.drafts} (not sent): to {', '.join(to)}, subject {subject!r}."
