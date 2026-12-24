#!/usr/bin/env python3
"""Build and atomically install only the external bridge, keeping dated backups."""

from pathlib import Path
import datetime
import os
import shutil
import subprocess
import tempfile
import sys

root = Path(__file__).resolve().parent
home = Path.home()
bin_dir = home / ".local/bin"
lib_dir = home / ".local/lib/denial-bridge"
unit_dir = home / ".config/systemd/user"
stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
backup = root / "backups" / stamp
backup.mkdir(parents=True)


def run(args):
    subprocess.run(args, check=True)


def install(src, dst, mode):
    dst.parent.mkdir(parents=True, exist_ok=True)
    if dst.exists():
        rel = dst.relative_to(home)
        old = backup / rel
        old.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(dst, old)
    fd, tmp = tempfile.mkstemp(prefix="." + dst.name + "-", dir=dst.parent)
    os.close(fd)
    try:
        shutil.copyfile(src, tmp)
        os.chmod(tmp, mode)
        os.replace(tmp, dst)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


from build import build_helpers

# Never replace an unrelated user-provided wtype command.
input_shim = bin_dir / "wtype"
if input_shim.exists() and b"from denial_input import is_mcp_caller" not in input_shim.read_bytes():
    raise RuntimeError(f"Refusing to overwrite unrelated {input_shim}; resolve PATH explicitly first")

build_helpers()
run([sys.executable, "-m", "unittest", "discover", "-s", str(root / "tests")])
for name in [
    "denial-wm",
    "denial-toplevels",
    "denial-components",
    "denial-click",
    "niri",
    "niri-ipcd",
    "denial-mcp-dbus",
    "wtype",
]:
    install(root / "bin" / name, bin_dir / name, 0o755)
for name in ["denial_bridge.py", "denial_input.py", "denial-match.so"]:
    install(root / "lib" / name, lib_dir / name, 0o644)
for unit in ["niri-ipcd.service", "denial-mcp-dbus.service"]:
    install(root / "systemd" / unit, unit_dir / unit, 0o644)
run(["systemctl", "--user", "daemon-reload"])
run(["systemctl", "--user", "enable", "niri-ipcd.service"])
run(["systemctl", "--user", "restart", "niri-ipcd.service"])
run(["systemctl", "--user", "is-active", "niri-ipcd.service"])
sys_path = str(root / "lib")
sys.path.insert(0, sys_path)
from denial_bridge import native_state

if native_state() is not None:
    run(["systemctl", "--user", "enable", "denial-mcp-dbus.service"])
    run(["systemctl", "--user", "restart", "denial-mcp-dbus.service"])
    run(["systemctl", "--user", "is-active", "denial-mcp-dbus.service"])
else:
    print(
        "Native plugin absent; legacy niri bridge installed. Run install_native.py for native window control."
    )
print(f"Installed external bridge. Backup: {backup}")
