#!/usr/bin/env python3
"""Build/activate the independent Denial plugin, then install external adapters."""

import datetime
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

root = Path(__file__).resolve().parent
state = (
    Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / ".local/state")))
    / "denial/plugins"
)
cfg = json.loads((state / "configuration.json").read_text())
plugin = root / "native_plugin"
(plugin / "pubspec_overrides.yaml").write_text(
    "dependency_overrides:\n  denial_sdk:\n    path: "
    + cfg["runtime"]
    + "/packages/denial_sdk\n  denial_flutter_sdk:\n    path: "
    + cfg["runtime"]
    + "/packages/denial_flutter_sdk\n"
)
stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
backup = root / "backups" / ("native-" + stamp)
backup.mkdir(parents=True)
for path in [
    state / "selection.json",
    Path.home() / ".config/denial/plugin-composition.json",
]:
    if path.exists():
        shutil.copy2(path, backup / path.name)
sys.path.insert(0, str(root / "lib"))
from denial_bridge import native_state, native_call

previous = native_state()
# Use no more than all but four permitted CPUs for AOT compilation.
cpus = sorted(os.sched_getaffinity(0))
build_cpus = cpus[: max(1, len(cpus) - 4)]
build_prefix = ["taskset", "-c", ",".join(map(str, build_cpus)), "denial-plugins"]
subprocess.run(["denial-plugins", "--local", "add", str(plugin)], check=True)
plan = json.loads(subprocess.check_output(build_prefix + ["plan"], text=True))
(root / "reports").mkdir(exist_ok=True)
(root / "reports/native-plan.json").write_text(json.dumps(plan, indent=2))
subprocess.run(build_prefix + ["build", plan["id"]], check=True)
# Keep focus only if no new compositor event establishes a different focus.
previous = native_state()
subprocess.run(["denial-plugins", "activate", plan["id"]], check=True)
current = None
for _ in range(50):
    try:
        current = native_state()
    except OSError:
        current = None
    if current:
        break
    time.sleep(0.1)
if not current:
    raise RuntimeError(
        "Native plugin did not expose its endpoint; inspect candidate before proceeding"
    )
if previous and previous.get("focused_window_id") and not current.get("focus_known"):
    target = previous["focused_window_id"]
    if any(w["id"] == target for w in current["windows"]):
        native_call("focus", id=target)
subprocess.run([sys.executable, str(root / "install.py")], check=True)
print(f'Native plugin active: {plan["id"]}; previous selection: {backup}')
