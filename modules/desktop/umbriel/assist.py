#!/usr/bin/env python3
"""umbriel-assist — what Umbriel and Noctalia do not do (yet), from outside.

Follows `umbriel subscribe windows,workspaces` (full JSON snapshots, one per
line). Why each job exists, and the upstream feature that would retire it:
docs/guides/umbriel-wishlist.md.

reveal           `umbriel-assist reveal` (bound to a swipe up) shows the dock
                 — and with --bar the bar — over open windows, until the
                 focused window changes: the "swipe up for the launcher" of a
                 phone or tablet. Noctalia hides both on a workspace with
                 windows (`smart_auto_hide`) and has no temporary reveal, so
                 the reveal switches smart hiding off (`noctalia msg
                 config-set dock.smart_auto_hide false`, `bar-auto-hide-set
                 off`) and the daemon switches it back on at the next focus
                 change.

--autotile       On every scrolling workspace: a lone window takes the full
                 width; when a second column arrives, both go to half width.
                 Three and more are left alone (the default extent applies to
                 new ones). Only the transitions to 1 and 1→2 are acted on, so
                 a width set by hand is not fought. Umbriel's extent actions
                 work on the focused window only, so this focuses, resizes and
                 gives the focus back.
"""

import json
import os
import subprocess
import sys
import time

UMBRIEL = os.environ.get("UMBRIEL", "umbriel")
NOCTALIA = os.environ.get("NOCTALIA", "noctalia")
REVEAL = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "umbriel-assist.reveal")


def run(*cmd):
    subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)


def umsg(*args):
    run(UMBRIEL, "msg", *args)


def noct(*args):
    run(NOCTALIA, "msg", *args)


def tiled(w):
    return not (w.get("floating") or w.get("minimized") or w.get("scratchpad")
                or w.get("fullscreen") or w.get("parent"))


def set_revealed(on, bar):
    noct("config-set", "dock.smart_auto_hide", "false" if on else "true")
    if bar:
        noct("bar-auto-hide-set", "off" if on else "smart")


class Assist:
    def __init__(self, bar, autotile):
        self.bar = bar
        self.autotile = autotile  # bool: tile every scrolling workspace
        self.windows = []
        self.workspaces = []
        self.focused = None
        self.columns = {}          # workspace id -> column count seen last
        self.busy = False          # our own focus juggling; ignore its events

    # ── reveal ─────────────────────────────────────────────────────────────
    def end_reveal_on_focus_change(self):
        ws = next((w for w in self.workspaces if w.get("focused")), None)
        focused = (ws or {}).get("focused_window") or None
        if focused != self.focused and not self.busy and os.path.exists(REVEAL):
            try:
                os.unlink(REVEAL)
            except OSError:
                pass
            set_revealed(False, self.bar)
        self.focused = focused

    # ── autotile ───────────────────────────────────────────────────────────
    def update_tiles(self):
        if not self.autotile or self.busy:
            return
        by_ws = {}
        for w in self.windows:
            if tiled(w):
                by_ws.setdefault(w["workspace"], []).append(w)
        for ws in self.workspaces:
            wid = ws["id"]
            if ws.get("layout") != "scrolling":
                self.columns.pop(wid, None)
                continue
            cols = {}
            for w in by_ws.get(wid, []):
                cols.setdefault(w.get("column", 0), w)
            n = len(cols)
            before = self.columns.get(wid, 0)
            self.columns[wid] = n
            if n == before:
                continue
            if n == 1:
                self.resize(list(cols.values()), 1.0, ws.get("focused_window"))
            elif n == 2 and before == 1:
                self.resize(list(cols.values()), 0.5, ws.get("focused_window"))

    def resize(self, wins, fraction, keep_focus):
        self.busy = True
        try:
            for w in wins:
                umsg("window-focus", w["id"])
                umsg("window-set-primary-extent", str(fraction))
            if keep_focus:
                umsg("window-focus", keep_focus)
        finally:
            self.busy = False

    # ── loop ───────────────────────────────────────────────────────────────
    def feed(self, line):
        try:
            ev = json.loads(line)
        except ValueError:
            return
        if ev.get("event") == "windows":
            self.windows = ev.get("data") or []
        elif ev.get("event") == "workspaces":
            self.workspaces = ev.get("data") or []
        else:
            return
        self.update_tiles()
        self.end_reveal_on_focus_change()

    def run(self):
        # A reveal left over from a previous session (or a crash) must not
        # keep the dock pinned up.
        if os.path.exists(REVEAL):
            os.unlink(REVEAL)
        set_revealed(False, self.bar)
        while True:
            p = subprocess.Popen([UMBRIEL, "subscribe", "windows,workspaces"],
                                 stdout=subprocess.PIPE, text=True, bufsize=1)
            for line in p.stdout:
                self.feed(line)
            p.wait()
            # The compositor went away (session ending) or restarted its IPC.
            time.sleep(1)


def main(argv):
    bar = "--bar" in argv
    if argv[:1] == ["reveal"]:
        with open(REVEAL, "w"):
            pass
        set_revealed(True, bar)
        return
    autotile = "--autotile" in argv
    Assist(bar, autotile).run()


if __name__ == "__main__":
    main(sys.argv[1:])
