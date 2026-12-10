"""Calendar and task tools over CalDAV: list and add events, list, add and complete tasks.

Same interface as `tools.Toolbox`. Nothing here deletes or edits an existing event. Calendars
named in `read_only` are never written. `host_header` lets the client reach a server on a link
address while presenting the name the server expects.
"""

from __future__ import annotations

import asyncio
import datetime as dt
from typing import Any
from zoneinfo import ZoneInfo

import caldav

from tools import _clip, _fn

_S = {"type": "string"}
_DT = {"type": "string", "description": "ISO date (2026-12-10) or date and time (2026-12-10T14:00)."}


TZ = ZoneInfo("Europe/Berlin")


def parse_when(value: str, tz: dt.tzinfo = TZ) -> dt.date | dt.datetime:
    """A date stays a date (all day); a time without an offset is local time in `tz`."""
    value = value.strip()
    if "T" not in value and " " not in value:
        return dt.date.fromisoformat(value)
    when = dt.datetime.fromisoformat(value)
    return when if when.tzinfo else when.replace(tzinfo=tz)


def _fmt(value: Any, tz: dt.tzinfo = TZ) -> str:
    if isinstance(value, dt.datetime):
        return (value.astimezone(tz) if value.tzinfo else value).strftime("%Y-%m-%d %H:%M")
    return str(value) if value is not None else ""


def event_line(comp: Any, calendar: str, tz: dt.tzinfo = TZ) -> str:
    start, end = comp.get("dtstart"), comp.get("dtend")
    where = f" · {comp.get('location')}" if comp.get("location") else ""
    title = f"{comp.get('summary', '(no title)')} · {calendar}{where}"
    if start is None:
        return f"- ? · {title}"
    if not isinstance(start.dt, dt.datetime):
        # All day: DTEND is exclusive.
        last = (end.dt - dt.timedelta(days=1)) if end is not None else start.dt
        span = str(start.dt) if last <= start.dt else f"{start.dt} – {last}"
        return f"- {span} (all day) · {title}"
    s, e = _fmt(start.dt, tz), _fmt(end.dt, tz) if end is not None else ""
    if e[:10] == s[:10]:
        e = e[11:]
    return f"- {s}{'–' + e if e else ''} · {title}"


def todo_line(comp: Any, calendar: str, tz: dt.tzinfo = TZ) -> str:
    due = comp.get("due")
    status = str(comp.get("status", "NEEDS-ACTION")).lower()
    return (f"- {comp.get('summary', '(no title)')} · {calendar}"
            f"{' · due ' + _fmt(due.dt, tz) if due else ''} · {status} · uid {comp.get('uid')}")


class CalendarTools:
    def __init__(self, *, url: str = "", user: str = "", password: str = "", host_header: str = "",
                 read_only: list[str] | None = None, client_factory=None) -> None:
        self.url, self.user, self.password = url, user, password
        self.host_header = host_header
        self.read_only = {n.lower() for n in (read_only or [])}
        self._client_factory = client_factory

    def schemas(self) -> list[dict]:
        if not (self.url and self.user and self.password):
            return []
        cal = {"type": "string", "description": "Calendar or task list name. Default: the first one."}
        return [
            _fn("calendar_events", "List calendar events between two dates (all calendars unless one is named).",
                {"start": _DT, "end": _DT, "calendar": cal}, ["start", "end"]),
            _fn("calendar_add_event", "Create a calendar event. Dates without a time make an all-day event; "
                "the end day is inclusive. Times are local (Europe/Berlin).",
                {"title": _S, "start": _DT, "end": _DT, "location": _S, "description": _S, "calendar": cal},
                ["title", "start", "end"]),
            _fn("todo_list", "List open tasks (all task lists unless one is named).",
                {"list": cal, "include_done": {"type": "boolean"}}, []),
            _fn("todo_add", "Add a task.", {"title": _S, "due": _DT, "list": cal,
                                             "priority": {"type": "string", "enum": ["low", "normal", "high"]}},
                ["title"]),
            _fn("todo_complete", "Mark a task done by its uid (from todo_list).", {"uid": _S}, ["uid"]),
        ]

    def owns(self, name: str) -> bool:
        return name in {s["function"]["name"] for s in self.schemas()}

    async def call(self, name: str, args: dict[str, Any], *, source: str = "") -> str:
        try:
            return await asyncio.to_thread(self._call, name, args)
        except Exception as err:  # noqa: BLE001 - a tool must not kill the turn
            return f"The tool failed: {type(err).__name__}: {err}"

    def _client(self):
        if self._client_factory:
            return self._client_factory()
        headers = {"Host": self.host_header} if self.host_header else None
        return caldav.DAVClient(url=self.url, username=self.user, password=self.password, headers=headers)

    def _calendars(self, kind: str) -> list:
        cals = self._client().principal().calendars()
        out = []
        for c in cals:
            try:
                comps = c.get_supported_components()
            except Exception:  # noqa: BLE001 - assume both when the server does not say
                comps = ["VEVENT", "VTODO"]
            if kind in comps:
                out.append(c)
        return out

    def _pick(self, kind: str, name: str | None, for_write: bool):
        cals = self._calendars(kind)
        if name:
            cals = [c for c in cals if (c.get_display_name() or "").lower() == name.lower()]
            if not cals:
                raise LookupError(f"no {'task list' if kind == 'VTODO' else 'calendar'} named {name!r}")
        if for_write:
            cals = [c for c in cals if (c.get_display_name() or "").lower() not in self.read_only]
            if not cals:
                raise PermissionError("that calendar is read-only for the agent")
        return cals

    def _call(self, name: str, args: dict[str, Any]) -> str:
        if name == "calendar_events":
            start, end = parse_when(args["start"]), parse_when(args["end"])
            if isinstance(end, dt.date) and not isinstance(end, dt.datetime):
                end = end + dt.timedelta(days=1)
            lines = []
            for c in self._pick("VEVENT", args.get("calendar"), False):
                for ev in c.search(start=start, end=end, event=True, expand=True):
                    comp = ev.icalendar_component
                    lines.append((_fmt(comp.get("dtstart").dt) if comp.get("dtstart") else "",
                                  event_line(comp, c.get_display_name())))
            return _clip("\n".join(line for _, line in sorted(lines))) or "No events."
        if name == "calendar_add_event":
            c = self._pick("VEVENT", args.get("calendar"), True)[0]
            extra = {k: args[k] for k in ("location", "description") if args.get(k)}
            start, end = parse_when(args["start"]), parse_when(args["end"])
            if not isinstance(end, dt.datetime):
                end = end + dt.timedelta(days=1)  # the tool's end day is inclusive; iCalendar's is not
            c.save_event(dtstart=start, dtend=end, summary=args["title"], **extra)
            return f"Event saved in {c.get_display_name()}: {args['title']} ({args['start']} – {args['end']})."
        if name == "todo_list":
            lines = []
            for c in self._pick("VTODO", args.get("list"), False):
                for t in c.todos(include_completed=bool(args.get("include_done"))):
                    lines.append(todo_line(t.icalendar_component, c.get_display_name()))
            return _clip("\n".join(lines)) or "No open tasks."
        if name == "todo_add":
            c = self._pick("VTODO", args.get("list"), True)[0]
            extra: dict[str, Any] = {}
            if args.get("due"):
                extra["due"] = parse_when(args["due"])
            if args.get("priority"):
                extra["priority"] = {"high": 1, "normal": 5, "low": 9}[args["priority"]]
            c.save_todo(summary=args["title"], **extra)
            return f"Task added to {c.get_display_name()}: {args['title']}."
        if name == "todo_complete":
            for c in self._pick("VTODO", None, True):
                for t in c.todos(include_completed=False):
                    if str(t.icalendar_component.get("uid")) == args.get("uid"):
                        t.complete()
                        return f"Done: {t.icalendar_component.get('summary')}."
            return f"No open task with uid {args.get('uid')!r} in a writable list."
        return f"Unknown tool {name}."
