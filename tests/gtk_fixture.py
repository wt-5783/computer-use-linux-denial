#!/usr/bin/env python3
"""Disposable identical Wayland windows, with app-side focus ground truth."""

import gi
import json
import os
from pathlib import Path
import signal
import sys
import time

gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, GLib, GLibUnix

root = Path(sys.argv[1])
root.mkdir(parents=True, exist_ok=True)
windows = []


def publish(*_):
    states = []
    for i, w in enumerate(windows):
        g = w.get_window()
        states.append(
            {
                "index": i,
                "active": w.is_active(),
                "size": list(w.get_size()),
                "gdk_state": int(g.get_state()) if g else None,
            }
        )
    path = root / "fixture.json"
    tmp = root / "fixture.tmp"
    tmp.write_text(
        json.dumps({"pid": os.getpid(), "windows": states, "ts": time.time()})
    )
    tmp.replace(path)
    return True


for i in range(2):
    w = Gtk.Window(title="Denial Bridge Duplicate Fixture")
    w.set_default_size(520, 360)
    label = Gtk.Label(
        label="Identical window content\nDenial bridge integration fixture"
    )
    w.add(label)
    w.connect("notify::is-active", publish)
    w.connect("configure-event", publish)
    w.connect("window-state-event", publish)
    windows.append(w)
    w.show_all()


def commands():
    p = root / "command.json"
    if p.exists():
        cmd = json.loads(p.read_text())
        p.unlink()
        if cmd["action"] == "quit":
            Gtk.main_quit()
            return False
        w = windows[cmd.get("index", 0)]
        if cmd["action"] == "minimize":
            w.iconify()
        if cmd["action"] == "present":
            w.present()
        if cmd["action"] == "maximize":
            w.maximize()
        if cmd["action"] == "fullscreen":
            w.fullscreen()
        if cmd["action"] == "unfullscreen":
            w.unfullscreen()
    return True


GLib.timeout_add(80, commands)
GLib.timeout_add(100, publish)
GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, lambda: Gtk.main_quit())
Gtk.main()
