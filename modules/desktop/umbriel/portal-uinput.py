#!/usr/bin/env python3
"""xdg-desktop-portal-uinput — a RemoteDesktop portal backend on /dev/uinput.

Why it exists: Valent (KDE Connect) types and moves the pointer for a phone
through the RemoteDesktop portal, and Umbriel's own portal has no
RemoteDesktop. This backend needs nothing from the compositor: it creates two
kernel input devices (a keyboard and a pointer) and the compositor sees them as
it would a USB keyboard and mouse. See docs/guides/umbriel-wishlist.md — drop
it once xdg-desktop-portal-umbriel implements RemoteDesktop.

It implements org.freedesktop.impl.portal.RemoteDesktop, version 1: the
Notify* calls (what libportal's xdp_session_pointer_motion & co. send, and
what Valent 1.0 uses). ConnectToEIS (version 2) is not offered, so clients
fall back to Notify*.

There is no permission dialog: a session is granted when it starts, and a
notification says which app got input control. Any process of the user can
already write /dev/uinput (the `uinput` group), so the portal adds no new
capability, only a way in for apps that ask through it.

Keysyms are turned into keycodes with the keymap the compositor uses (layout,
variant and options passed in by the Nix wrapper), so `@` on a German layout
is AltGr+Q, not Shift+2.
"""

import asyncio
import logging
import os
import subprocess
import sys

import evdev
from evdev import UInput, ecodes as e
from dbus_next import Variant
from dbus_next.aio import MessageBus
from dbus_next.constants import PropertyAccess
from dbus_next.service import ServiceInterface, dbus_property, method, signal
from xkbcommon import xkb

BUS_NAME = "org.freedesktop.impl.portal.desktop.uinput"
PORTAL_PATH = "/org/freedesktop/portal/desktop"

DEVICE_KEYBOARD = 1
DEVICE_POINTER = 2

log = logging.getLogger("portal-uinput")


class Keymap:
    """keysym -> (evdev keycode, modifiers to hold), from the session's layout."""

    SHIFT = e.KEY_LEFTSHIFT
    ALTGR = e.KEY_RIGHTALT

    def __init__(self, layout, variant, options):
        ctx = xkb.Context()
        km = ctx.keymap_new_from_names(
            layout=layout or "us", variant=variant or None, options=options or None
        )
        self.table = {}
        # Level 0 plain, 1 Shift, 2 AltGr, 3 Shift+AltGr. The first hit wins,
        # so the plainest way to type a symbol is the one used.
        for kc in km:
            levels = km.num_levels_for_key(kc, 0)
            for level in range(min(levels, 4)):
                mods = [[], [self.SHIFT], [self.ALTGR], [self.SHIFT, self.ALTGR]][level]
                for sym in km.key_get_syms_by_level(kc, 0, level):
                    self.table.setdefault(sym, (kc - 8, mods))

    def lookup(self, keysym):
        return self.table.get(keysym)


class Devices:
    """The two uinput devices, created on the first session and kept."""

    def __init__(self):
        self.kbd = None
        self.ptr = None
        self.wheel = [0.0, 0.0]

    def ensure(self, types):
        if types & DEVICE_KEYBOARD and self.kbd is None:
            keys = [k for k in e.keys if isinstance(k, int) and k < e.BTN_MISC]
            self.kbd = UInput({e.EV_KEY: keys}, name="Remote input keyboard (portal)")
        if types & DEVICE_POINTER and self.ptr is None:
            self.ptr = UInput(
                {
                    e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE, e.BTN_SIDE, e.BTN_EXTRA],
                    e.EV_REL: [e.REL_X, e.REL_Y, e.REL_WHEEL, e.REL_HWHEEL,
                               e.REL_WHEEL_HI_RES, e.REL_HWHEEL_HI_RES],
                },
                name="Remote input pointer (portal)",
            )

    def motion(self, dx, dy):
        if self.ptr is None:
            return
        self.ptr.write(e.EV_REL, e.REL_X, int(round(dx)))
        self.ptr.write(e.EV_REL, e.REL_Y, int(round(dy)))
        self.ptr.syn()

    def button(self, button, state):
        if self.ptr is None:
            return
        self.ptr.write(e.EV_KEY, button, 1 if state else 0)
        self.ptr.syn()

    def axis(self, dx, dy):
        # Smooth scroll in "pixels" (portal: dy > 0 scrolls down). 120
        # hi-res units are one wheel detent; ~15 px per detent feels like a
        # touchpad. The wheel axis counts up for "up", hence the minus.
        if self.ptr is None:
            return
        for i, (delta, hi, lo) in enumerate(
            ((-dy, e.REL_WHEEL_HI_RES, e.REL_WHEEL), (dx, e.REL_HWHEEL_HI_RES, e.REL_HWHEEL))
        ):
            if not delta:
                continue
            units = delta * 8.0
            self.ptr.write(e.EV_REL, hi, int(round(units)))
            self.wheel[i] += units
            while abs(self.wheel[i]) >= 120:
                step = 1 if self.wheel[i] > 0 else -1
                self.ptr.write(e.EV_REL, lo, step)
                self.wheel[i] -= 120 * step
        self.ptr.syn()

    def axis_discrete(self, axis, steps):
        if self.ptr is None:
            return
        if axis == 0:  # vertical; portal steps > 0 scroll down
            self.ptr.write(e.EV_REL, e.REL_WHEEL, -steps)
            self.ptr.write(e.EV_REL, e.REL_WHEEL_HI_RES, -steps * 120)
        else:
            self.ptr.write(e.EV_REL, e.REL_HWHEEL, steps)
            self.ptr.write(e.EV_REL, e.REL_HWHEEL_HI_RES, steps * 120)
        self.ptr.syn()

    def key(self, keycode, state):
        if self.kbd is None:
            return
        self.kbd.write(e.EV_KEY, keycode, 1 if state else 0)
        self.kbd.syn()


class Session(ServiceInterface):
    def __init__(self, backend, path, app_id):
        super().__init__("org.freedesktop.impl.portal.Session")
        self.backend = backend
        self.path = path
        self.app_id = app_id
        self.types = 0
        self.started = False

    @method()
    def Close(self):
        self.backend.drop(self.path)

    @signal()
    def Closed(self) -> "":
        return None

    @dbus_property(access=PropertyAccess.READ)
    def version(self) -> "u":
        return 1


class RemoteDesktop(ServiceInterface):
    def __init__(self, bus, keymap):
        super().__init__("org.freedesktop.impl.portal.RemoteDesktop")
        self.bus = bus
        self.keymap = keymap
        self.devices = Devices()
        self.sessions = {}

    def drop(self, path):
        s = self.sessions.pop(path, None)
        if s is not None:
            self.bus.unexport(path, s)
            log.info("session %s (%s) closed", path, s.app_id)

    def active(self, path):
        s = self.sessions.get(path)
        return s if s is not None and s.started else None

    @method()
    def CreateSession(self, handle: "o", session_handle: "o", app_id: "s",
                      options: "a{sv}") -> "ua{sv}":
        s = Session(self, session_handle, app_id)
        self.bus.export(session_handle, s)
        self.sessions[session_handle] = s
        log.info("session %s for %r", session_handle, app_id or "(host app)")
        return [0, {"session_id": Variant("s", session_handle.rsplit("/", 1)[-1])}]

    @method()
    def SelectDevices(self, handle: "o", session_handle: "o", app_id: "s",
                      options: "a{sv}") -> "ua{sv}":
        s = self.sessions.get(session_handle)
        if s is None:
            return [2, {}]
        wanted = options.get("types")
        s.types = (wanted.value if wanted else DEVICE_KEYBOARD | DEVICE_POINTER) & (
            DEVICE_KEYBOARD | DEVICE_POINTER
        )
        return [0, {}]

    @method()
    def Start(self, handle: "o", session_handle: "o", app_id: "s",
              parent_window: "s", options: "a{sv}") -> "ua{sv}":
        s = self.sessions.get(session_handle)
        if s is None:
            return [2, {}]
        if not s.types:
            s.types = DEVICE_KEYBOARD | DEVICE_POINTER
        try:
            self.devices.ensure(s.types)
        except OSError as err:
            log.error("cannot open /dev/uinput: %s", err)
            return [2, {}]
        s.started = True
        notify(app_id)
        results = {"devices": Variant("u", s.types)}
        # Persistent sessions (Valent asks for one) get their token echoed
        # back: there is no dialog to skip, so any token restores.
        persist = options.get("persist_mode")
        if persist is not None and persist.value:
            results["persist_mode"] = Variant("u", persist.value)
            results["restore_data"] = Variant("(suv)", ["uinput", 1, Variant("s", "granted")])
        return [0, results]

    @method()
    def NotifyPointerMotion(self, session_handle: "o", options: "a{sv}",
                            dx: "d", dy: "d"):
        if self.active(session_handle):
            self.devices.motion(dx, dy)

    @method()
    def NotifyPointerMotionAbsolute(self, session_handle: "o", options: "a{sv}",
                                    stream: "u", x: "d", y: "d"):
        # Needs a ScreenCast stream to be meaningful; not offered.
        pass

    @method()
    def NotifyPointerButton(self, session_handle: "o", options: "a{sv}",
                            button: "i", state: "u"):
        if self.active(session_handle):
            self.devices.button(button, state)

    @method()
    def NotifyPointerAxis(self, session_handle: "o", options: "a{sv}",
                          dx: "d", dy: "d"):
        if self.active(session_handle):
            self.devices.axis(dx, dy)

    @method()
    def NotifyPointerAxisDiscrete(self, session_handle: "o", options: "a{sv}",
                                  axis: "u", steps: "i"):
        if self.active(session_handle):
            self.devices.axis_discrete(axis, steps)

    @method()
    def NotifyKeyboardKeycode(self, session_handle: "o", options: "a{sv}",
                              keycode: "i", state: "u"):
        if self.active(session_handle):
            self.devices.key(keycode, state)

    @method()
    def NotifyKeyboardKeysym(self, session_handle: "o", options: "a{sv}",
                             keysym: "i", state: "u"):
        if not self.active(session_handle):
            return
        hit = self.keymap.lookup(keysym)
        if hit is None:
            log.warning("keysym 0x%x is not on this keyboard layout; dropped", keysym)
            return
        keycode, mods = hit
        if state:
            for m in mods:
                self.devices.key(m, 1)
            self.devices.key(keycode, 1)
        else:
            self.devices.key(keycode, 0)
            for m in reversed(mods):
                self.devices.key(m, 0)

    @method()
    def NotifyTouchDown(self, session_handle: "o", options: "a{sv}",
                        stream: "u", slot: "u", x: "d", y: "d"):
        pass

    @method()
    def NotifyTouchMotion(self, session_handle: "o", options: "a{sv}",
                          stream: "u", slot: "u", x: "d", y: "d"):
        pass

    @method()
    def NotifyTouchUp(self, session_handle: "o", options: "a{sv}", slot: "u"):
        pass

    @dbus_property(access=PropertyAccess.READ)
    def AvailableDeviceTypes(self) -> "u":
        return DEVICE_KEYBOARD | DEVICE_POINTER

    @dbus_property(access=PropertyAccess.READ)
    def version(self) -> "u":
        return 1


def notify(app_id):
    who = app_id or "An application"
    try:
        subprocess.Popen(
            ["notify-send", "--app-name=Remote input", "--icon=input-keyboard",
             "Remote input", f"{who} can now control the keyboard and pointer."],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
    except OSError:
        pass


async def main():
    logging.basicConfig(level=logging.INFO, format="%(name)s: %(message)s")
    keymap = Keymap(
        os.environ.get("PORTAL_UINPUT_XKB_LAYOUT"),
        os.environ.get("PORTAL_UINPUT_XKB_VARIANT"),
        os.environ.get("PORTAL_UINPUT_XKB_OPTIONS"),
    )
    bus = await MessageBus().connect()
    bus.export(PORTAL_PATH, RemoteDesktop(bus, keymap))
    await bus.request_name(BUS_NAME)
    log.info("ready (%d keysyms mapped)", len(keymap.table))
    await bus.wait_for_disconnect()


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--keysym":
        # Debug helper: show how a keysym would be typed.
        km = Keymap(os.environ.get("PORTAL_UINPUT_XKB_LAYOUT"),
                    os.environ.get("PORTAL_UINPUT_XKB_VARIANT"),
                    os.environ.get("PORTAL_UINPUT_XKB_OPTIONS"))
        for name in sys.argv[2:]:
            sym = xkb.keysym_from_name(name)
            print(name, hex(sym), km.lookup(sym))
        sys.exit(0)
    asyncio.run(main())
