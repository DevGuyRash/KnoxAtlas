#!/usr/bin/env python3
"""Drive an exact archived Atlas build on its owned native X display."""

import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import time
import zipfile

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("atlas_probe", ROOT / "tools/probe.py")
PROBE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PROBE)
JAR_PIN = "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def tree_digest(path):
    result = hashlib.sha256()
    for child in sorted(path.rglob("*")):
        if child.is_file():
            result.update(str(child.relative_to(path)).encode())
            result.update(child.read_bytes())
    return result.hexdigest()


def stage(args, state):
    if state.exists() and any(state.iterdir()):
        raise ValueError("stage requires an empty owned state")
    game = args.game.expanduser().resolve()
    archive = args.archive.expanduser().resolve()
    origin = args.clone_client.expanduser().resolve()
    expected_origin = Path.home() / ".local/state/app-verification/KnoxAtlas/compat42-22-2/solo/client"
    if origin != expected_origin or not origin.is_dir():
        raise ValueError("only the explicitly owned stopped solo fixture can be cloned")
    old_manifest = json.loads((origin.parent / "probe.json").read_text())
    if old_manifest.get("processes"):
        raise ValueError("the fixture manifest must have no live process records")
    if digest(game / "projectzomboid.jar") != args.expected_jar_sha256:
        raise ValueError("game JAR does not match the exact approved runtime")
    if digest(archive) != args.archive_sha256:
        raise ValueError("archive does not match its frozen hash")
    state.mkdir(parents=True, mode=0o700)
    client = state / "client"
    shutil.copytree(origin, client)
    shutil.rmtree(client / "mods")
    (client / "mods/KnoxAtlas").mkdir(parents=True)
    package_files = {}
    prefix = "KnoxAtlas/Contents/mods/KnoxAtlas/"
    with zipfile.ZipFile(archive) as package:
        for info in package.infolist():
            if not info.filename.startswith(prefix) or info.is_dir():
                continue
            relative = Path(info.filename.removeprefix(prefix))
            if relative.is_absolute() or ".." in relative.parts:
                raise ValueError("archive contains an unsafe runtime path")
            target = client / "mods/KnoxAtlas" / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            data = package.read(info)
            target.write_bytes(data)
            package_files[str(relative)] = hashlib.sha256(data).hexdigest()
    if "42/mod.info" not in package_files:
        raise ValueError("archive does not contain an Atlas mod")
    fixture = ROOT / "tests/live/fixtures/AtlasVerify"
    shutil.copytree(fixture, client / "mods/AtlasVerify")
    (client / "mods/default.txt").write_text("VERSION = 1,\nmods\n{\n    mod = KnoxAtlas,\n    mod = AtlasVerify,\n}\nmaps\n{\n}\n")
    evidence = client / "Lua/AtlasVerify"
    if evidence.exists():
        shutil.rmtree(evidence)
    manifest = {"schema_version": 1, "game": str(game), "state": str(state), "processes": {},
                "subject": "atlas", "mod_id": "KnoxAtlas", "server_opt_in": False,
                "archive": str(archive), "archive_sha256": args.archive_sha256,
                "game_jar_sha256": args.expected_jar_sha256, "package_files": package_files,
                "observer_sha256": tree_digest(fixture), "cache_origin": str(origin),
                "created_at": time.time(), "server_launched": False, "credentials_created": False}
    PROBE.write_json(state / "probe.json", manifest)
    return {"state": str(state), "archive_sha256": args.archive_sha256,
            "package_files": len(package_files), "observer_sha256": manifest["observer_sha256"]}


def install(args, state):
    manifest = json.loads((state / "probe.json").read_text())
    if manifest["state"] != str(state):
        raise ValueError("state identity does not match this directory")
    for record in manifest["processes"].values():
        if PROBE.owned_process(record, state):
            raise ValueError("native Quit to desktop must finish before installing another archive")
    archive = args.archive.expanduser().resolve()
    if digest(archive) != args.archive_sha256:
        raise ValueError("archive does not match its frozen hash")
    if digest(Path(manifest["game"]) / "projectzomboid.jar") != manifest["game_jar_sha256"]:
        raise ValueError("the staged game JAR identity changed")
    snapshot = state / ("completed-" + manifest["archive_sha256"][:12])
    snapshot.mkdir(exist_ok=True)
    for name in ("probe.json", "display.json", "doctor.json", "client-stdout.txt"):
        source = state / name
        if source.exists():
            shutil.copy2(source, snapshot / name)
    observed = state / "client/Lua/AtlasVerify"
    if observed.exists() and not (snapshot / "AtlasVerify").exists():
        shutil.copytree(observed, snapshot / "AtlasVerify")
    staging = state / "client/mods/KnoxAtlas.staging"
    if staging.exists():
        raise ValueError("a previous archive staging directory needs inspection")
    staging.mkdir()
    files = {}
    prefix = "KnoxAtlas/Contents/mods/KnoxAtlas/"
    with zipfile.ZipFile(archive) as package:
        for info in package.infolist():
            if not info.filename.startswith(prefix) or info.is_dir():
                continue
            relative = Path(info.filename.removeprefix(prefix))
            if relative.is_absolute() or ".." in relative.parts:
                raise ValueError("archive contains an unsafe runtime path")
            target = staging / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            data = package.read(info)
            target.write_bytes(data)
            files[str(relative)] = hashlib.sha256(data).hexdigest()
    if "42/mod.info" not in files:
        raise ValueError("archive does not contain an Atlas mod")
    shutil.rmtree(state / "client/mods/KnoxAtlas")
    staging.rename(state / "client/mods/KnoxAtlas")
    fixture = ROOT / "tests/live/fixtures/AtlasVerify"
    shutil.rmtree(state / "client/mods/AtlasVerify")
    shutil.copytree(fixture, state / "client/mods/AtlasVerify")
    if observed.exists():
        shutil.rmtree(observed)
    (state / "client-stdout.txt").unlink(missing_ok=True)
    manifest["process_history"] = manifest.get("process_history", []) + list(manifest["processes"].values())
    manifest.update({"processes": {}, "archive": str(archive), "archive_sha256": args.archive_sha256,
                     "package_files": files, "observer_sha256": tree_digest(fixture), "installed_at": time.time()})
    PROBE.write_json(state / "probe.json", manifest)
    return {"state": str(state), "archive_sha256": args.archive_sha256, "package_files": len(files),
            "preserved_native_cache": True, "previous_evidence": str(snapshot)}


def display_server(display):
    matches = []
    known = display.get("xvfb")
    candidates = [str(known["pid"])] if known else []
    parent = os.getppid()
    if not known:
        for _ in range(4):
            ancestor = Path("/proc") / str(parent)
            if ancestor.joinpath("comm").read_text().strip() == "xvfb-run":
                candidates = ancestor.joinpath(f"task/{parent}/children").read_text().split()
                break
            parent = int(ancestor.joinpath("stat").read_text().rsplit(")", 1)[1].split()[1])
    for pid in candidates:
        entry = Path("/proc") / pid
        if not entry.exists() or (entry / "comm").read_text().strip() != "Xvfb":
            continue
        identity = PROBE.process_identity(int(pid))
        if not identity or not identity[1] or Path(identity[1][0]).name != "Xvfb":
            continue
        argv = identity[1]
        if display["DISPLAY"] not in argv:
            continue
        server_env = dict(item.split(b"=", 1) for item in (entry / "environ").read_bytes().split(b"\0") if b"=" in item)
        authority = argv[argv.index("-auth") + 1] if "-auth" in argv else server_env.get(b"XAUTHORITY", b"").decode()
        if authority != display["XAUTHORITY"]:
            continue
        if entry.stat().st_uid == os.getuid():
            matches.append({"pid": int(entry.name), "start_ticks": identity[0]})
    if len(matches) != 1:
        raise ValueError("expected one owned Xvfb server for the display and authority")
    return matches[0]


def owned(state):
    manifest = json.loads((state / "probe.json").read_text())
    if manifest["state"] != str(state):
        raise ValueError("state identity does not match the requested directory")
    record = manifest["processes"].get("client")
    if not record or not PROBE.owned_process(record, state):
        raise ValueError("the owned client is not running")
    if digest(Path(manifest["game"]) / "projectzomboid.jar") != manifest["game_jar_sha256"]:
        raise ValueError("the owned game's JAR identity changed")
    display = json.loads((state / "display.json").read_text())
    process_env = dict(item.split(b"=", 1) for item in Path(f"/proc/{record['pid']}/environ").read_bytes().split(b"\0") if b"=" in item)
    if process_env.get(b"DISPLAY", b"").decode() != display["DISPLAY"]:
        raise ValueError("client display does not match the owned display")
    if process_env.get(b"XAUTHORITY", b"").decode() != display.get("XAUTHORITY", ""):
        raise ValueError("client X authority does not match the owned display")
    if display_server(display) != display.get("xvfb"):
        raise ValueError("owned Xvfb process identity changed")
    env = dict(os.environ, **{key: display[key] for key in ("DISPLAY", "XAUTHORITY")})
    matches = subprocess.run(["xdotool", "search", "--pid", str(record["pid"]), "--name", "^Project Zomboid$"], env=env, check=True, capture_output=True, text=True).stdout.splitlines()
    if len(matches) != 1:
        raise ValueError("expected one exact owned Project Zomboid window")
    window = matches[0]
    window_pid = subprocess.run(["xdotool", "getwindowpid", window], env=env, check=True, capture_output=True, text=True).stdout.strip()
    if int(window_pid) != record["pid"]:
        raise ValueError("window PID does not match client ownership")
    return manifest, record, env, window


def drive(args, state):
    manifest, record, env, window = owned(state)
    def xdo(*parts):
        return subprocess.run(["xdotool", *map(str, parts)], env=env, check=True, capture_output=True, text=True)
    xdo("windowfocus", "--sync", window)
    if args.command == "doctor":
        result = {"owned": True, "pid": record["pid"], "start_ticks": record["start_ticks"],
                  "window": window, "display": env["DISPLAY"], "jar_sha256": manifest["game_jar_sha256"],
                  "archive_sha256": manifest["archive_sha256"]}
        PROBE.write_json(state / "doctor.json", result)
        return result
    if args.command == "resize":
        if len(args.xy or []) != 2 or not all(640 <= value <= 3840 for value in args.xy):
            raise ValueError("resize requires two bounded native window dimensions")
        xdo("windowsize", "--sync", window, *args.xy)
    elif args.command == "shot":
        target = state / args.value
        if target.parent.resolve() != state:
            raise ValueError("screenshots must be direct children of the owned state")
        subprocess.run(["import", "-window", window, str(target)], env=env, check=True)
    elif args.command in {"click", "right", "move", "double", "control"}:
        if args.command == "control":
            report = json.loads((state / "client/Lua/AtlasVerify/controls.json").read_text())
            rows = [row for row in report["controls"] if row.get("visible") is not False and args.value in {row.get("title"), row.get("text"), row.get("path")}]
            if len(rows) != 1:
                raise ValueError(f"expected one named control, found {len(rows)}")
            row = rows[0]
            x, y = row["x"] + row["width"] / 2, row["y"] + row["height"] / 2
        else:
            x, y = args.xy
        geometry = xdo("getwindowgeometry", "--shell", window).stdout
        origin = dict(line.split("=", 1) for line in geometry.splitlines() if "=" in line)
        xdo("mousemove", int(origin["X"]) + int(x), int(origin["Y"]) + int(y))
        time.sleep(0.25)
        if args.command != "move":
            button = "3" if args.command == "right" else "1"
            xdo("mousedown", button)
            time.sleep(0.18)
            xdo("mouseup", button)
            if args.command == "double":
                time.sleep(0.1)
                xdo("click", button)
    elif args.command == "key":
        keys = args.value.split("+")
        try:
            for key in keys:
                xdo("keydown", key)
                time.sleep(0.1)
            time.sleep(args.duration)
        finally:
            for key in reversed(keys):
                xdo("keyup", key)
                time.sleep(0.2)
    elif args.command == "type":
        xdo("type", "--clearmodifiers", "--delay", "100", args.value)
    elif args.command == "type-file":
        path = Path(args.value).resolve()
        if not path.is_relative_to(state) or path.stat().st_mode & 0o077:
            raise ValueError("sensitive input must be an owned mode-600 file")
        xdo("type", "--clearmodifiers", "--delay", "100", "--file", path)
    elif args.command == "scroll":
        xdo("click", "--repeat", int(args.value), "--delay", "80", "5" if args.down else "4")
    elif args.command == "drag":
        x1, y1, x2, y2 = args.xy
        geometry = xdo("getwindowgeometry", "--shell", window).stdout
        origin = dict(line.split("=", 1) for line in geometry.splitlines() if "=" in line)
        ox, oy = int(origin["X"]), int(origin["Y"])
        xdo("mousemove", ox + x1, oy + y1)
        xdo("mousedown", "1")
        try:
            time.sleep(0.3)
            xdo("mousemove", ox + x2, oy + y2)
            time.sleep(0.5)
        finally:
            xdo("mouseup", "1")
    time.sleep(0.4)
    with (state / "actions.jsonl").open("a") as output:
        output.write(json.dumps({"at": time.time(), "command": args.command, "pid": record["pid"], "window": window,
                                 "value": "<owned private file>" if args.command == "type-file" else args.value, "xy": args.xy}) + "\n")
    return {"completed": args.command, "pid": record["pid"], "window": window}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["stage", "install", "launch", "doctor", "resize", "shot", "click", "right", "move", "double", "control", "key", "type", "type-file", "scroll", "drag"])
    parser.add_argument("--state", required=True)
    parser.add_argument("--game", type=Path)
    parser.add_argument("--archive", type=Path)
    parser.add_argument("--archive-sha256")
    parser.add_argument("--expected-jar-sha256", default=JAR_PIN)
    parser.add_argument("--clone-client", type=Path)
    parser.add_argument("--value")
    parser.add_argument("--xy", nargs="+", type=int)
    parser.add_argument("--duration", type=float, default=0.2)
    parser.add_argument("--down", action="store_true")
    args = parser.parse_args()
    state = PROBE.state_path(args.state)
    if args.command == "stage":
        result = stage(args, state)
    elif args.command == "install":
        result = install(args, state)
    elif args.command == "launch":
        if not os.environ.get("DISPLAY") or not os.environ.get("XAUTHORITY"):
            raise ValueError("launch requires a fresh owned xvfb-run display")
        display = {key: os.environ[key] for key in ("DISPLAY", "XAUTHORITY")}
        display["xvfb"] = display_server(display)
        PROBE.write_json(state / "display.json", display)
        manifest = json.loads((state / "probe.json").read_text())
        if digest(Path(manifest["game"]) / "projectzomboid.jar") != manifest["game_jar_sha256"]:
            raise ValueError("game JAR does not match the staged runtime")
        args.command, args.dry_run, args.foreground = "launch-client", False, True
        result = PROBE.launch(args, state, manifest)
        manifest["processes"]["client"] = result
        PROBE.write_json(state / "probe.json", manifest)
    else:
        result = drive(args, state)
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
