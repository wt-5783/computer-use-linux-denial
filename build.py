#!/usr/bin/env python3
"""Build local C helpers without installing or touching the desktop session."""

import os
from pathlib import Path
import shlex
import subprocess

ROOT = Path(__file__).resolve().parent


def build_helpers():
    compiler = shlex.split(os.environ.get("CC", "cc"))
    flags = ["-Wall", "-Wextra", "-Werror"]
    targets = [
        (["-O3"], "lib/denial-components.c", "bin/denial-components"),
        (["-shared", "-fPIC", "-O3"], "lib/denial-match.c", "lib/denial-match.so"),
        (["-O2"], "lib/denial-click.c", "bin/denial-click"),
    ]
    for options, source, output in targets:
        subprocess.run(
            compiler + options + flags + ["-o", str(ROOT / output), str(ROOT / source)],
            check=True,
            cwd=ROOT,
        )


if __name__ == "__main__":
    build_helpers()
