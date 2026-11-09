#!/usr/bin/env python3
"""Build a reproducible Workshop-layout archive without developer fixtures."""

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def build(output):
    mod = ROOT / "Contents/mods/KnoxAtlas"
    info = dict(line.split("=", 1) for line in (mod / "42/mod.info").read_text().splitlines() if "=" in line)
    if info.get("id") != "KnoxAtlas" or info.get("require"):
        raise ValueError("KnoxAtlas must retain its standalone native mod ID")
    files = sorted(path for path in (ROOT / "Contents").rglob("*") if path.is_file())
    if not files:
        raise ValueError("No client runtime to package")
    compiler = shutil.which("luac5.1")
    lua_count = 0
    for path in files:
        relative = path.relative_to(ROOT).as_posix()
        if path.suffix.lower() in {".jar", ".class", ".exe", ".dll", ".so", ".py", ".db"}:
            raise ValueError(f"Non-runtime artifact in package: {relative}")
        if path.suffix == ".lua":
            if "/media/lua/client/" not in relative:
                raise ValueError(f"Executable Lua outside client runtime: {relative}")
            if not compiler:
                raise ValueError("luac5.1 is required to verify the release runtime syntax")
            subprocess.run([compiler, "-p", str(path)], check=True)
            lua_count += 1
    included = files + [ROOT / "workshop.txt", ROOT / "README.md", ROOT / "PRD.md"]
    included += sorted((ROOT / "docs").glob("*.md"))
    for optional in [ROOT / "preview.png", ROOT / "LICENSE", ROOT / "NOTICE.md", ROOT / ".audit/decisions.tsv"]:
        if optional.is_file():
            included.append(optional)
    output.parent.mkdir(parents=True, exist_ok=True)
    manifest = {"schema": 1, "modId": "KnoxAtlas", "luaModules": lua_count, "files": {}}
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for path in sorted(included):
            relative = path.relative_to(ROOT).as_posix()
            data = path.read_bytes()
            manifest["files"][relative] = hashlib.sha256(data).hexdigest()
            entry = zipfile.ZipInfo("KnoxAtlas/" + relative, (2026, 1, 1, 0, 0, 0))
            entry.compress_type = zipfile.ZIP_DEFLATED
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, data)
    manifest["archiveSha256"] = hashlib.sha256(output.read_bytes()).hexdigest()
    output.with_suffix(".manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    return {"archive": str(output), "sha256": manifest["archiveSha256"], "clientLuaModules": lua_count, "files": len(included)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "dist/KnoxAtlas.zip")
    args = parser.parse_args()
    print(json.dumps(build(args.output), indent=2))


if __name__ == "__main__":
    main()
