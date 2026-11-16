#!/usr/bin/env python3
"""Reject Lua globals absent from the supported game's ordinary Kahlua runtime."""

import argparse
from pathlib import Path
import re
import shutil
import subprocess

from export_vanilla_sources import tokens


ROOT = Path(__file__).resolve().parents[1]
GENERATED = ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/BuiltinSnapshotsData"
GENERATED_NAMES = {"Metadata.lua", *(f"Part{number:02d}.lua" for number in range(1, 6))}


def check(path, compiler):
    source = path.read_text(encoding="utf-8")
    if not re.search(r"\bnext\b", source):
        return
    if not any(token.kind == "name" and token.value == "next" for token in tokens(source)):
        return
    result = subprocess.run([compiler, "-l", "-p", str(path)], text=True,
                            capture_output=True, timeout=20, check=True)
    if re.search(r"\bGETGLOBAL\b[^\n]*;\s+next\s*$", result.stdout, re.MULTILINE):
        raise ValueError(str(path) + ": global next is unavailable in native Kahlua; use Tables.any, pairs, or ipairs")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="*", type=Path)
    args = parser.parse_args()
    compiler = shutil.which("luac5.1")
    if not compiler:
        parser.error("luac5.1 is required")
    paths = args.paths or [path for directory in (ROOT / "Contents", ROOT / "tests")
                           for path in directory.rglob("*.lua")
                           if path.parent != GENERATED or path.name not in GENERATED_NAMES]
    try:
        for path in paths:
            check(path, compiler)
    except (OSError, ValueError, subprocess.SubprocessError) as failure:
        parser.exit(1, str(failure) + "\n")
    print(f"PASS native Lua global compatibility for {len(paths)} source files")


if __name__ == "__main__":
    main()
