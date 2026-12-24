"""Shared transport/state for the external Denial bridge; no compositor patches."""

import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import socket
import tempfile
import time

XDG = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
RUNTIME = Path(os.environ.get("DENIAL_BRIDGE_RUNTIME", str(XDG / "denial-bridge")))
STATE = RUNTIME / "state.json"
CONTROL = os.environ.get("DENIAL_SOCKET", str(XDG / "denial/control.sock"))


def runtime():
    RUNTIME.mkdir(mode=0o700, parents=True, exist_ok=True)
    if RUNTIME.stat().st_uid != os.getuid():
        raise RuntimeError("runtime directory is not owned by current user")
    RUNTIME.chmod(0o700)


@contextlib.contextmanager
def operation_lock(timeout=45):
    runtime()
    with open(RUNTIME / "operation.lock", "a") as f:
        deadline = time.monotonic() + timeout
        while True:
            try:
                fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() >= deadline:
                    raise TimeoutError("another bridge operation is still running")
                time.sleep(0.025)
        try:
            yield
        finally:
            fcntl.flock(f, fcntl.LOCK_UN)


def load_state():
    try:
        with STATE.open() as f:
            st = json.load(f)
        return st if isinstance(st, dict) else {}
    except (OSError, ValueError):
        return {}


def save_state(st):
    runtime()
    fd, path = tempfile.mkstemp(prefix=".state-", dir=RUNTIME)
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(st, f, ensure_ascii=False)
        os.replace(path, STATE)
    finally:
        if os.path.exists(path):
            os.unlink(path)


def denial_call(method, params=None):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(3)
        s.connect(CONTROL)
        s.sendall(
            (
                json.dumps({"id": 1, "version": 1, "method": method, "params": params})
                + "\n"
            ).encode()
        )
        data = bytearray()
        while b"\n" not in data:
            chunk = s.recv(65536)
            if not chunk:
                raise ConnectionError("Denial closed without a complete response")
            data.extend(chunk)
            if len(data) > 4 * 1024 * 1024:
                raise ValueError("Denial reply too large")
    rep = json.loads(data.split(b"\n", 1)[0])
    if not rep.get("ok"):
        raise RuntimeError(f'{method}: {rep.get("error", rep)}')
    return rep.get("result", {})


def activity():
    a = denial_call("ui.get").get("session_activity")
    if not isinstance(a, dict) or "locked" not in a:
        raise RuntimeError("session lock/focus state unavailable")
    return a


def ensure_input_allowed():
    a = activity()
    if a["locked"]:
        raise RuntimeError("session locked; input refused")
    if a.get("shell_captures_keyboard"):
        raise RuntimeError(
            "shell overlay owns keyboard; close it before targeting a window"
        )
    return a


def stable_id(identifier):
    return int(hashlib.md5(identifier.encode()).hexdigest()[:12], 16)


def live_outputs():
    r = denial_call("outputs.get")
    return [
        o for o in r.get("outputs", []) if o.get("enabled") and o.get("connected")
    ], r.get("serial")


def desktop_geometry(outputs):
    if not outputs:
        raise RuntimeError("no enabled outputs")
    minx = min(o["x"] for o in outputs)
    miny = min(o["y"] for o in outputs)
    maxx = max(o["x"] + o["logical_width"] for o in outputs)
    maxy = max(o["y"] + o["logical_height"] for o in outputs)
    return minx, miny, maxx - minx, maxy - miny


def focus_cache_valid(st, tls, a, serial):
    c = st.get("focus_observation") or {}
    if a.get("locked") or a.get("shell_captures_keyboard"):
        return False
    if c.get("output_serial") != serial or c.get("ids") != sorted(
        t["identifier"] for t in tls
    ):
        return False
    age = time.monotonic() - c.get("mono", -1e12)
    idle = a.get("input_idle_ms")
    # No event may have occurred after the observation. A small margin accounts
    # for rounded IPC idle milliseconds, never a seconds-long focus lease.
    return (
        0 <= age < 2
        and isinstance(idle, (int, float))
        and idle / 1000 >= age + c.get("idle", 0) - 0.003
    )


NATIVE_SOCKET = RUNTIME / "native.sock"


def native_call(method="state", **params):
    """Talk only to the same-user plugin endpoint hosted by deniald."""
    import stat

    endpoint = RUNTIME / "native-endpoint.json"
    path = NATIVE_SOCKET
    if endpoint.exists():
        pointer = json.loads(endpoint.read_text())
        path = Path(pointer["path"])
        if (
            path.parent.resolve() != RUNTIME.resolve()
            or not path.name.startswith("native.")
            or path.suffix != ".sock"
        ):
            raise RuntimeError("invalid native endpoint manifest")
    meta = path.lstat()
    if not stat.S_ISSOCK(meta.st_mode) or meta.st_uid != os.getuid():
        raise RuntimeError("native endpoint is not an owned Unix socket")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(4)
        s.connect(str(path))
        import struct

        peer_pid, peer_uid, _ = struct.unpack(
            "3i", s.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12)
        )
        if (
            peer_uid != os.getuid()
            or Path(f"/proc/{peer_pid}/comm").read_text().strip() != "deniald"
        ):
            raise RuntimeError("native endpoint is not hosted by current-user deniald")
        s.sendall((json.dumps({"method": method, **params}, ensure_ascii=False) + "\n").encode())
        data = bytearray()
        while b"\n" not in data:
            chunk = s.recv(65536)
            if not chunk:
                raise ConnectionError("native endpoint closed before reply")
            data.extend(chunk)
            if len(data) > 4 * 1024 * 1024:
                raise ValueError("native reply too large")
    response = json.loads(data.split(b"\n", 1)[0])
    if not response.get("ok"):
        raise RuntimeError(response.get("error", "native operation failed"))
    result = response["result"]
    if result.get("version") != 1 or result.get("backend") != "denial-native-plugin":
        raise RuntimeError("unsupported native bridge protocol")
    result["focused_window_id"] = native_focused_id(result)
    return result


def native_focused_id(state):
    target = state.get("focused_window_id")
    w = next((w for w in state["windows"] if w["id"] == target), None)
    if w is None or w.get("minimized"):
        return None
    o = next((o for o in state["outputs"] if o["monitor_id"] == w["monitor_id"]), None)
    if o is None or (
        not w.get("pinned") and w["workspace_id"] != o["active_workspace"]
    ):
        return None
    return target


def native_state():
    try:
        return native_call()
    except (FileNotFoundError, ConnectionRefusedError):
        return None


def round_pixel(value):
    import math

    return math.floor(value + 0.5) if value >= 0 else math.ceil(value - 0.5)


def compositor_windows_by_id():
    """Fetch compositor window metadata (pid, focused, x11) from deniald windows.get."""
    try:
        rows = denial_call("windows.get").get("windows", [])
    except Exception:
        return {}
    by_id = {}
    for row in rows:
        if not isinstance(row, dict):
            continue
        raw_id = row.get("id")
        try:
            wid = int(raw_id)
        except (TypeError, ValueError):
            continue
        by_id[wid] = row
    return by_id


def native_window_infos(state):
    """MCP desktop-pixel records from native scene geometry, without screenshots."""
    scales = {o["scale"] for o in state["outputs"]}
    scale = next(iter(scales)) if len(scales) == 1 else None
    blocked = state["locked"] or state["overlay"]
    a = activity()
    blocked = blocked or a["locked"] or a.get("shell_captures_keyboard", False)
    compositor_meta = compositor_windows_by_id()
    focused_id = native_focused_id(state)
    focus_known = bool(state.get("focus_known")) or focused_id is not None
    output_map = {o["monitor_id"]: o for o in state["outputs"]}
    rows = []
    for w in state["windows"]:
        g = w.get("bounds")
        bounds = (
            {k: round_pixel(g[k] * scale) for k in ("x", "y", "width", "height")}
            if g and scale
            else None
        )
        meta = compositor_meta.get(w["id"]) or {}
        raw_pid = meta.get("pid")
        pid = raw_pid if isinstance(raw_pid, int) and not isinstance(raw_pid, bool) and raw_pid > 0 else None
        raw_x11 = meta.get("x11")
        client_type = "x11" if raw_x11 is True else ("wayland" if raw_x11 is False else None)
        if focus_known:
            is_focused = focused_id == w["id"]
        else:
            o = output_map.get(w.get("monitor_id"))
            on_active_ws = o is not None and (
                bool(w.get("pinned")) or w.get("workspace_id") == o.get("active_workspace")
            )
            is_focused = bool(meta.get("focused")) and not w.get("minimized") and on_active_ws
        rows.append(
            {
                "window_id": w["id"],
                "title": w["title"],
                "app_id": w["app_id"],
                "wm_class": w["app_id"],
                "pid": pid,
                "bounds": bounds,
                "workspace": w["workspace_id"],
                "focused": not blocked and is_focused,
                "hidden": w["minimized"],
                "client_type": client_type,
                "backend": "denial-native",
            }
        )
    return rows
