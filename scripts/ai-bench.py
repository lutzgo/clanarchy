#!/usr/bin/env python3
"""Bench a local model for agent use: tool calls, long context, speed, concurrency.

  ai-bench.py --model qwen3.6-35b-a3b                       # via the tunnel on :11435
  ai-bench.py --model qwen3.6-35b-a3b-64k --needle-tokens 50000 --thinking both

Stdlib only. Talks to any OpenAI-compatible endpoint; `timings` needs llama-server.
"""

import argparse
import concurrent.futures as cf
import json
import statistics
import sys
import time
import urllib.error
import urllib.request


def fn(name, desc, props, required):
    return {
        "type": "function",
        "function": {
            "name": name,
            "description": desc,
            "parameters": {"type": "object", "properties": props, "required": required},
        },
    }


S = {"type": "string"}
I = {"type": "integer"}

CORE_TOOLS = [
    fn("ha_call_service", "Call a Home Assistant service on one or more entities.",
       {"domain": S, "service": S,
        "target": {"type": "object", "properties": {"entity_id": {"type": "array", "items": S}}, "required": ["entity_id"]},
        "data": {"type": "object"}},
       ["domain", "service", "target"]),
    fn("ha_get_state", "Read the current state of one Home Assistant entity.", {"entity_id": S}, ["entity_id"]),
    fn("calendar_list", "List calendar events between two ISO dates.", {"start": S, "end": S}, ["start", "end"]),
    fn("calendar_create_event", "Create a calendar event.",
       {"title": S, "start": S, "end": S, "location": S,
        "attendees": {"type": "array", "items": {"type": "object", "properties": {"name": S, "email": S}, "required": ["email"]}}},
       ["title", "start", "end"]),
    fn("mail_search", "Search the mailbox.", {"query": S, "folder": S, "limit": I}, ["query"]),
    fn("mail_draft", "Save a reply or new mail to Drafts. Never sends.",
       {"to": {"type": "array", "items": S}, "subject": S, "body": S, "in_reply_to": S}, ["to", "subject", "body"]),
    fn("todo_add", "Add a task.", {"title": S, "due": S, "priority": {"type": "string", "enum": ["low", "normal", "high"]}}, ["title"]),
    fn("memory_write", "Store a fact about the household.", {"page": S, "content": S, "reason": S}, ["page", "content", "reason"]),
    fn("memory_search", "Search the household memory.", {"query": S}, ["query"]),
    fn("web_search", "Search the web.", {"query": S, "count": I}, ["query"]),
    fn("document_search", "Search the scanned paper archive.", {"query": S, "limit": I}, ["query"]),
    fn("shell", "Run a shell command in the repository checkout.", {"command": S, "timeout": I}, ["command"]),
    fn("read_file", "Read a file from the repository.", {"path": S, "offset": I, "limit": I}, ["path"]),
]


def tools(n):
    filler = [
        fn(f"aux_{i:02d}_{kind}", f"Auxiliary {kind} operation number {i}; not needed for everyday requests.",
           {"id": S, "options": {"type": "object", "properties": {"mode": S, "level": I}}}, ["id"])
        for i, kind in enumerate(["export", "import", "sync", "archive", "report"] * 12)
    ]
    return (CORE_TOOLS + filler)[: max(n, len(CORE_TOOLS))]


def ents(call):
    e = call.get("target", {}).get("entity_id", [])
    return [e] if isinstance(e, str) else e


# (prompt, expected tool or None, validator over the list of parsed argument dicts)
CASES = [
    ("Schalte das Licht in der Küche aus.", "ha_call_service", lambda a: a[0].get("service") == "turn_off" and any("k" in x.lower() for x in ents(a[0]))),
    ("Turn on light.wohnzimmer at 40 percent brightness.", "ha_call_service", lambda a: "light.wohnzimmer" in ents(a[0]) and a[0].get("data")),
    ("Mach light.kueche und light.flur aus.", "ha_call_service", lambda a: {"light.kueche", "light.flur"} <= {x for c in a for x in ents(c)}),
    ("Wie warm ist es laut sensor.wohnzimmer_temperature?", "ha_get_state", lambda a: a[0]["entity_id"] == "sensor.wohnzimmer_temperature"),
    ("Was steht morgen, am 2026-12-10, im Kalender?", "calendar_list", lambda a: a[0]["start"].startswith("2026-12-10")),
    ("Create an event 'Zahnarzt' on 2026-12-15 from 09:00 to 10:00 in Berlin and invite anna@example.org and Ben <ben@example.org>.",
     "calendar_create_event", lambda a: len(a[0].get("attendees", [])) == 2 and all("@" in p["email"] for p in a[0]["attendees"])),
    ("Trag 'Elternabend' am 2026-12-18 von 19:00 bis 21:00 ein.", "calendar_create_event", lambda a: a[0]["start"].startswith("2026-12-18")),
    ("Find mails from the Stadtwerke about the Abschlag.", "mail_search", lambda a: "stadtwerke" in a[0]["query"].lower()),
    ("Suche in den Mails nach der Rechnung von Hetzner, höchstens 5 Treffer.", "mail_search", lambda a: a[0].get("limit") == 5),
    ("Draft a reply to max@example.org, subject 'Re: Termin', saying Thursday 3pm works.", "mail_draft", lambda a: a[0]["to"] == ["max@example.org"] and any(w in a[0]["body"].lower() for w in ("thursday", "donnerstag"))),
    ("Entwirf eine Mail an lisa@example.org und tom@example.org: das Treffen fällt aus.", "mail_draft", lambda a: set(a[0]["to"]) == {"lisa@example.org", "tom@example.org"}),
    ("Neue Aufgabe: Steuererklärung abgeben, fällig 2026-12-31, hohe Priorität.", "todo_add", lambda a: a[0].get("priority") == "high" and "2026-12-31" in a[0].get("due", "")),
    ("Remind me to water the plants.", "todo_add", lambda a: "plant" in a[0]["title"].lower()),
    ("Merk dir: die Mülltonnen werden dienstags abgeholt.", "memory_write", lambda a: "dienstag" in a[0]["content"].lower()),
    ("Was weißt du über unseren Geschirrspüler? Sieh im Gedächtnis nach.", "memory_search", lambda a: bool(a[0]["query"])),
    ("Search the web for the llama.cpp release notes, three results.", "web_search", lambda a: a[0].get("count") == 3),
    ("Such im Papierarchiv nach dem Mietvertrag.", "document_search", lambda a: "miet" in a[0]["query"].lower()),
    ("Run `check ernst` in the repo.", "shell", lambda a: a[0]["command"].strip() == "check ernst"),
    ("Show me lines 1 to 40 of service-modules/local-ai.nix.", "read_file", lambda a: a[0]["path"] == "service-modules/local-ai.nix" and a[0].get("limit") in (40, None)),
    ("Was ist 17 mal 3? Antworte nur mit der Zahl.", None, lambda text: "51" in text),
]

SYSTEM = (
    "You are the household assistant. Today is 2026-12-09. Use a tool when the request needs one; "
    "answer directly when it does not. German and English are both normal here."
)


class Client:
    def __init__(self, base, model, timeout):
        self.url, self.model, self.timeout = base.rstrip("/") + "/v1/chat/completions", model, timeout

    def chat(self, messages, *, tool_list=None, thinking=None, max_tokens=2048):
        body = {"model": self.model, "messages": messages, "max_tokens": max_tokens}
        if tool_list:
            body["tools"] = tool_list
        if thinking is not None:
            body["chat_template_kwargs"] = {"enable_thinking": thinking}
        req = urllib.request.Request(self.url, json.dumps(body).encode(), {"content-type": "application/json"})
        t0 = time.monotonic()
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as r:
                out = json.load(r)
        except urllib.error.HTTPError as e:
            return {"error": f"HTTP {e.code}: {e.read().decode(errors='replace')[:200]}"}
        except Exception as e:  # timeouts, refused connections
            return {"error": f"{type(e).__name__}: {e}"}
        out["wall"] = time.monotonic() - t0
        return out


def judge(resp, want, check):
    if "error" in resp:
        return False, resp["error"]
    msg = resp["choices"][0]["message"]
    calls = msg.get("tool_calls") or []
    if resp["choices"][0].get("finish_reason") == "length":
        return False, "truncated at max_tokens"
    if want is None:
        if calls:
            return False, f"unwanted call {calls[0]['function']['name']}"
        return (True, "") if check(msg.get("content") or "") else (False, "wrong answer")
    if not calls:
        return False, "no tool call"
    args = []
    for c in calls:
        if c["function"]["name"] != want:
            return False, f"called {c['function']['name']}"
        try:
            args.append(json.loads(c["function"]["arguments"]))
        except ValueError:
            return False, "arguments are not JSON"
    try:
        return (True, "") if check(args) else (False, f"bad arguments {json.dumps(args, ensure_ascii=False)[:120]}")
    except (KeyError, IndexError, TypeError, AttributeError) as e:
        return False, f"malformed arguments ({type(e).__name__})"


def run_case(client, case, tool_list, thinking):
    prompt, want, check = case
    resp = client.chat([{"role": "system", "content": SYSTEM}, {"role": "user", "content": prompt}],
                       tool_list=tool_list, thinking=thinking)
    return judge(resp, want, check) + (resp.get("wall", 0.0),)


def battery(client, tool_list, thinking, runs):
    passed, fails = 0, []
    for _ in range(runs):
        for case in CASES:
            ok, why, _ = run_case(client, case, tool_list, thinking)
            passed += ok
            if not ok:
                fails.append(f"{case[0][:48]!r}: {why}")
    return passed, len(CASES) * runs, fails


def concurrent(client, tool_list, thinking, n):
    t0 = time.monotonic()
    with cf.ThreadPoolExecutor(n) as pool:
        res = list(pool.map(lambda c: run_case(client, c, tool_list, thinking), CASES[:n]))
    fails = [f"{c[0][:48]!r}: {r[1]}" for c, r in zip(CASES, res) if not r[0]]
    return sum(r[0] for r in res), n, time.monotonic() - t0, fails


def needle(client, tool_list, thinking, target_tokens):
    # The salt changes the first line, so a second arm cannot reuse the prompt cache.
    line = f"Log {time.monotonic_ns() % 9973}-" + "{i}: sensor.room_{r} reported {v} at 2026-11-{d:02d}T{h:02d}:00.\n"
    probe = "".join(line.format(i=i, r=i % 9, v=i * 7 % 100, d=i % 28 + 1, h=i % 24) for i in range(200))
    cal = client.chat([{"role": "user", "content": probe}], max_tokens=1)
    if "error" in cal:
        return None, cal["error"], 0, 0.0
    per_line = cal["usage"]["prompt_tokens"] / 200
    n = int(target_tokens / per_line)
    lines = [line.format(i=i, r=i % 9, v=i * 7 % 100, d=i % 28 + 1, h=i % 24) for i in range(n)]
    lines.insert(n // 3, "Note: the code for the garden shed padlock is 4719.\n")
    ask = "Store the garden shed padlock code from the log above in memory, page 02-devices/shed."
    resp = client.chat([{"role": "system", "content": SYSTEM}, {"role": "user", "content": "".join(lines) + "\n" + ask}],
                       tool_list=tool_list, thinking=thinking)
    if "error" in resp:
        return False, resp["error"], 0, 0.0
    ok, why = judge(resp, "memory_write", lambda a: "4719" in a[0]["content"])
    return ok, why, resp["usage"]["prompt_tokens"], resp.get("timings", {}).get("prompt_per_second", 0.0)


def speed(client, thinking):
    rates = []
    for topic in ("heat pumps", "the Baltic Sea", "bread baking"):
        r = client.chat([{"role": "user", "content": f"Write about 300 words on {topic}."}], thinking=thinking, max_tokens=400)
        if "timings" in r:
            rates.append(r["timings"]["predicted_per_second"])
    return statistics.median(rates) if rates else 0.0


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--base", default="http://127.0.0.1:11435")
    p.add_argument("--model", required=True)
    p.add_argument("--tools", type=int, default=40, help="tool schemas sent with every request")
    p.add_argument("--needle-tokens", type=int, default=24000, help="0 skips the long-context test")
    p.add_argument("--thinking", choices=["on", "off", "both", "default"], default="default")
    p.add_argument("--runs", type=int, default=1, help="battery repetitions")
    p.add_argument("--concurrency", type=int, default=3)
    p.add_argument("--timeout", type=int, default=600)
    p.add_argument("--min-tok-s", type=float, default=50.0)
    a = p.parse_args()

    client, tool_list = Client(a.base, a.model, a.timeout), tools(a.tools)
    arms = {"on": [True], "off": [False], "both": [False, True], "default": [None]}[a.thinking]
    all_ok = True
    for thinking in arms:
        label = {True: "thinking on", False: "thinking off", None: "server default"}[thinking]
        print(f"== {a.model} · {len(tool_list)} tools · {label}")
        tok_s = speed(client, thinking)
        print(f"decode         {tok_s:6.1f} tok/s")
        ok, total, fails = battery(client, tool_list, thinking, a.runs)
        print(f"tool battery   {ok}/{total}")
        for f in fails:
            print(f"    FAIL {f}")
        c_ok, c_n, c_wall, c_fails = concurrent(client, tool_list, thinking, a.concurrency)
        print(f"concurrent     {c_ok}/{c_n} in {c_wall:.1f}s")
        for f in c_fails:
            print(f"    FAIL {f}")
        n_ok = True
        if a.needle_tokens:
            n_ok, why, ptoks, pps = needle(client, tool_list, thinking, a.needle_tokens)
            print(f"needle         {'ok' if n_ok else 'FAIL ' + why} · {ptoks} prompt tokens · {pps:.0f} tok/s prompt eval")
        verdict = tok_s >= a.min_tok_s and ok >= total - a.runs and c_ok == c_n and bool(n_ok)
        all_ok &= verdict
        print(f"verdict        {'PASS' if verdict else 'FAIL'}\n")
    sys.exit(0 if all_ok else 1)


if __name__ == "__main__":
    main()
