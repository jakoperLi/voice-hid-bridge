"""Replay report transitions from the native firmware test against a local Linux input widget."""
import ctypes
import json
import os
import pathlib
import sys
import tempfile

import gi
gi.require_version("Gtk", "3.0")
gi.require_version("Vte", "2.91")
from gi.repository import GLib, Gtk, Vte

X = ctypes.CDLL("libX11.so.6")
X.XOpenDisplay.restype = ctypes.c_void_p
X.XOpenDisplay.argtypes = [ctypes.c_char_p]
X.XStringToKeysym.restype = ctypes.c_ulong
X.XStringToKeysym.argtypes = [ctypes.c_char_p]
X.XKeysymToKeycode.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
X.XKeysymToKeycode.restype = ctypes.c_uint8
X.XFlush.argtypes = [ctypes.c_void_p]
X.XAutoRepeatOff.argtypes = [ctypes.c_void_p]
XT = ctypes.CDLL("libXtst.so.6")
XT.XTestFakeKeyEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_int, ctypes.c_ulong]

KEYS = dict(enumerate("abcdefghijklmnopqrstuvwxyz1234567890", 0x04)) | {
    0x28: "Return", 0x2A: "BackSpace", 0x2C: "space", 0x2D: "minus", 0x2E: "equal",
    0x2F: "bracketleft", 0x30: "bracketright", 0x31: "backslash", 0x33: "semicolon",
    0x34: "apostrophe", 0x35: "grave", 0x36: "comma", 0x37: "period", 0x38: "slash",
}
MODS = ((1, "Control_L"), (2, "Shift_L"))


def main():
    payload = json.load(sys.stdin)
    rows, text = payload["reports"], payload["text"]
    kind = sys.argv[1]
    submit = payload.get("submit", kind != "gtk-no-repeat")
    screen = X.XOpenDisplay(None)
    assert screen
    if kind == "gtk-no-repeat":
        X.XAutoRepeatOff(screen)
        X.XFlush(screen)
    window = Gtk.Window(title="DualKey replay")
    window.set_default_size(500, 300)
    # The VTE target captures keyboard bytes directly; it never runs a shell.
    if kind == "vte":
        widget = Vte.Terminal()
        expected = (text + ("\r" if submit else "")).encode()
    else:
        widget = Gtk.TextView()
        expected = text + ("\n" if submit else "")
    window.add(widget)
    window.show_all(); window.present(); widget.grab_focus()
    if kind == "vte":
        tmp = tempfile.TemporaryDirectory()
        data = pathlib.Path(tmp.name, "received")
        ready = pathlib.Path(tmp.name, "ready")
        code = "import os,sys,tty; tty.setraw(0); open(sys.argv[2],'w').close(); f=open(sys.argv[1],'ab',buffering=0)\nwhile chunk := os.read(0,64): f.write(chunk)"
        def spawned(_term, _pid, error, _data):
            if error:
                print(error, file=sys.stderr); Gtk.main_quit()
        widget.spawn_async(Vte.PtyFlags.DEFAULT, "/tmp", ["/usr/bin/python3", "-c", code, str(data), str(ready)],
                           [], GLib.SpawnFlags(0), None, None, 3000, None, spawned, None)

    def key(name, down):
        keycode = X.XKeysymToKeycode(screen, X.XStringToKeysym(name.encode()))
        assert keycode and XT.XTestFakeKeyEvent(screen, keycode, int(down), 0)

    pos, previous, mods, usage = 0, 0, 0, 0
    passed = False
    def check():
        nonlocal passed
        if kind == "vte":
            received = data.read_bytes() if data.exists() else b""
        else:
            buf = widget.get_buffer()
            received = buf.get_text(*buf.get_bounds(), True)
        passed = received == expected
        print(f"{kind}: {('PASS' if passed else 'FAIL')} {received!r}")
        if not passed:
            print(f"expected {expected!r}", file=sys.stderr)
        Gtk.main_quit()
        return False

    def replay():
        nonlocal pos, previous, mods, usage
        if kind == "vte" and not ready.exists():
            GLib.timeout_add(50, replay); return False
        timestamp, new_mods, new_usage = rows[pos]
        if previous == 0:
            # Xvfb may start without a window manager; explicitly focus the target.
            widget.grab_focus()
        if usage and usage != new_usage:
            key(KEYS[usage], False)
        for bit, name in MODS:
            if (new_mods ^ mods) & bit:
                key(name, bool(new_mods & bit))
        if new_usage and new_usage != usage:
            key(KEYS[new_usage], True)
        X.XFlush(screen)
        previous, mods, usage, pos = timestamp, new_mods, new_usage, pos + 1
        if pos == len(rows):
            GLib.timeout_add(450, check)
        else:
            GLib.timeout_add(max(3, min(300, rows[pos][0]-previous if rows[pos][0]-previous < 500 else 90)), replay)
        return False

    GLib.timeout_add(350, replay)
    def timed_out():
        print("Linux replay timed out", file=sys.stderr); Gtk.main_quit(); return False
    GLib.timeout_add_seconds(38, timed_out)
    Gtk.main()
    if kind == "vte":
        window.destroy()
        tmp.cleanup()
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
