#!/usr/bin/env python3
"""Check finite scenario refusals and ownership with neutral Python-only controls."""

import ast
import ctypes
import json
import os
from pathlib import Path
import resource
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from unittest import mock
from types import SimpleNamespace
import zlib

import scenarios


def require(value, message):
    if not value:
        raise AssertionError(message)


def refuses(operation, message):
    try:
        operation()
    except ValueError:
        return
    raise AssertionError(message)


def until(predicate, seconds=3):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if predicate():
            return
        time.sleep(0.01)
    raise AssertionError("bounded control handshake did not arrive")


def check_cli(work):
    for scenario in ("T01", "T14", "T18"):
        evidence = work / scenario
        command = [sys.executable, "-B", str(Path(scenarios.__file__)), "--scenario", scenario, "--context", "mp",
                   "--subject-state", str(work / "absent-state"), "--inputs", str(work / "absent-inputs"),
                   "--expected", str(work / "absent-expected"), "--evidence", str(evidence), "--seconds", "1", "--cleanup-seconds", "1"]
        result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
        require(result.returncode == 2, "unsupported MP must exit blocked before any launch or state read")
        receipt = json.loads((evidence / "receipt.json").read_text())
        require(receipt["schema"] == 1 and receipt["status"] == "blocked" and receipt["qualification"]["complete"] is False,
                "blocked CLI must use the existing incomplete receipt shape")
        require(receipt["requirements"] == {} and receipt["settings"] == {} and receipt["environment"]["tags"] == [],
                "a control run cannot emit licensed-client identity or satisfy a requirement")
        proof = {"path": scenario + "/receipt.json", "sha256": scenarios.PROBE.digest(evidence / "receipt.json")}
        checked, missing = scenarios.COMPLETION.read_receipt(proof, work, receipt["runtimeFingerprint"], None,
            {"sources": {}, "evidencePolicy": {"requiredEnvironmentFields": ["build", "platform", "modFingerprint"]}})
        require(checked["status"] == "blocked" and "Receipt explicitly declares incomplete qualification" in missing,
                "the existing strict receipt reader must retain blocked observations as incomplete")
        require(not (work / "absent-state").exists(), "missing prerequisites must not create a native cache")
        repeat = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
        require(repeat.returncode == 1, "an existing immutable receipt directory must not be overwritten")
    result = subprocess.run([sys.executable, "-B", str(Path(scenarios.__file__)), "--help"], stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, timeout=10)
    require(result.returncode == 0 and "--subject-state" in result.stdout, "the scenario command must expose its actual inputs")


def store(cache, count):
    scope = '{"id":"independent-scene","world":"disposable"}'
    data = json.dumps({"state": {"containers": {"crate": {"baseline": {"count": count}}}}}, separators=(",", ":")).encode()
    directory = cache / "Lua/KnoxAtlas/private" / f"{zlib.adler32(scope.encode()):08x}-{len(scope)}"
    directory.mkdir(parents=True)
    segment = directory / "memory.a.001.part.txt"
    segment.write_bytes(data)
    envelope = {"format": "knoxatlas-store", "formatVersion": 1, "scope": scope, "kind": "memory", "generation": 1,
                "bytes": len(data), "checksum": f"{zlib.adler32(data):08x}", "segments": [
                    {"path": str(segment.relative_to(cache / "Lua")), "bytes": len(data), "checksum": f"{zlib.adler32(data):08x}"}]}
    (directory / "memory.a.json").write_text(json.dumps(envelope))
    return segment


def check_readback(work):
    before, after = work / "before", work / "after"
    store(before, 3)
    segment = store(after, 5)
    baseline = {"phase": "before_launch", "privateStore": scenarios.readback.read_store(before, strict=True)}
    observed = {"phase": "closed_offline", "privateStore": scenarios.readback.read_store(after, strict=True)}
    key = next(iter(baseline["privateStore"]["latest"]))
    path = ["state", "containers", "crate", "baseline", "count"]
    rules = [{"key": key, "path": path, "source": "independent control scene with five direct items", "value": 5}]
    findings = scenarios.readback.compare_state(baseline, observed, rules)
    require(findings[0]["observed"] == 5 and findings[0]["result"] == "equal", "independent native-format readback must observe five authored items")
    rules[0].pop("value")
    rules[0]["retain"] = True
    findings = scenarios.readback.compare_state(baseline, observed, rules)
    require(findings[0]["expected"] == 3 and findings[0]["observed"] == 5 and findings[0]["result"] == "different",
            "retention must compare the original independent baseline rather than adopt the current value")
    segment.write_bytes(segment.read_bytes()[:-1])
    corrupt = {"phase": "closed_offline", "privateStore": scenarios.readback.read_store(after)}
    refuses(lambda: scenarios.readback.compare_state(baseline, corrupt, rules), "corruption cannot support a semantic assertion")


def check_journals(work):
    path = work / "actions.jsonl"
    rows = [{"at": 10, "command": "click", "xy": [20, 30], "value": None},
            {"at": 11.5, "command": "key", "xy": None, "value": "ctrl+F7"}]
    path.write_text("\n".join(json.dumps(row) for row in rows))
    require(scenarios.journal(path) == [(["click", "--xy", "20", "30"], 0), (["key", "--value", "ctrl+F7"], 1.5)],
            "existing driver records must replay normal actions and observed gaps")
    for change in ({"command": "quitkey"}, {"command": "scroll", "value": "1"}, {"at": True}, {"at": -1}, {"xy": [True, 2]}):
        invalid = [{**rows[0], **change}, rows[1]]
        path.write_text("\n".join(json.dumps(row) for row in invalid))
        refuses(lambda: scenarios.journal(path), "unsupported or ambiguous historical actions must fail before input")
    path.write_text(json.dumps({"at": 1, "command": "quitclick", "xy": [10, 10]}))
    require(scenarios.journal(path, quit_only=True) == [(["quitclick", "--xy", "10", "10"], 0)], "normal Quit must retain the existing final input operation")


def check_commands(work):
    control = work / "scenario-control-child.py"
    control.write_text("import os,pathlib,signal,subprocess,sys\n"
                       "mode,ready=sys.argv[1:]\n"
                       "if mode=='orphan':\n"
                       " child=subprocess.Popen([sys.executable,'-B','-c','import signal; signal.pause()'])\n"
                       " pathlib.Path(ready).write_text(str(child.pid))\n"
                       " os._exit(0)\n"
                       "if mode=='stubborn': signal.signal(signal.SIGTERM,signal.SIG_IGN)\n"
                       "pathlib.Path(ready).write_text(str(os.getpid()))\n"
                       "signal.pause()\n")
    child_pids = []
    for mode in ("cancel", "timeout", "stubborn", "orphan"):
        marker = work / (mode + ".ready")
        deadline = scenarios.Deadline(0.05 if mode == "timeout" else 3, 3)
        command = scenarios.Command([sys.executable, "-B", control, mode, marker], work / (mode + ".log"), deadline)
        child_pids.append(command.process.pid)
        try:
            until(marker.exists)
            child_pids.append(int(marker.read_text()))
            if mode == "cancel":
                deadline.cancelled = signal.SIGTERM
                refuses(command.wait, "cancellation must fail and settle its admitted child")
            elif mode in {"timeout", "orphan"}:
                refuses(lambda: command.wait(seconds=0.05), "timeout or an orphan cannot pass command completion")
            else:
                command.stop(grace=0.05)
            require(command.process.poll() is not None and not scenarios.group_members(command.process.pid),
                    "every controlled command group must be reaped before its outcome is accepted")
        finally:
            command.stop(grace=0.05)
    deadline = scenarios.Deadline(1, 1)
    deadline.cancelled = signal.SIGINT
    absent = work / "not-admitted.log"
    refuses(lambda: scenarios.Command([sys.executable, "-B", control, "cancel", absent], absent, deadline),
            "pre-admission cancellation must prevent spawn and log creation")
    require(not absent.exists(), "cancelled admission must have no command side effect")
    require(all(not Path(f"/proc/{pid}").exists() for pid in child_pids), "no exact controlled child may remain")


def forbidden(*args, **kwargs):
    raise AssertionError("native and process operations are forbidden in pure controls")


def closed(scope, value):
    key = scenarios.readback.digest(scope) + "/settings"
    return {"phase": "closed_offline", "privateStore": {"errors": [], "latest": {
        key: {"payload": {"values": {"chosen": value}}, "contentSha256": scenarios.readback.digest(value)}}}}


def observation(world="world-a", value=7):
    identity = {"id": world, "world": world, "generation": "native-save-identity", "character": "account"}
    text = json.dumps(identity, separators=(",", ":"), sort_keys=True)
    return {"initialized": True, "capturedAtMs": 201000, "scope": {"world": world, "storageIdentity": identity},
            "storageScope": text, "subject": {"readOnly": True, "mode": "sp", "playerPresent": True, "world": world},
            "privateState": {"settings": {"values": {"chosen": value}}}}


def check_scope():
    first = observation()
    scope = first["storageScope"]
    key = scenarios.readback.digest(scope) + "/settings"
    rule = [{"key": key, "path": ["values", "chosen"], "source": "independently chosen seven", "value": 7}]
    first_closed = closed(scope, 7)
    second = observation("world-b", 2)
    retained = closed(second["storageScope"], 2)
    retained["privateStore"]["latest"].update(first_closed["privateStore"]["latest"])
    require(scenarios.readback.compare_state(first_closed, retained, rule)[0]["result"] == "equal",
            "the rejected closed-file comparison accepts unchanged A beside world B")
    refuses(lambda: scenarios.bind_closed(retained, scenarios.observed_scope(second), rule),
            "unchanged A files cannot establish a B observation as reopening A")
    refuses(lambda: scenarios.live_findings(second, rule, first_closed), "live B values cannot restore an A partition")
    require(scenarios.live_findings(first, rule, first_closed)[0]["result"] == "equal", "same-scope live value seven must compare equal")
    scenarios.bind_closed(first_closed, scope, rule)
    require(scenarios.live_findings(observation(value=2), rule, first_closed)[0]["result"] == "different",
            "unchanged persisted seven cannot substitute for an actual live value two")
    wrong = observation()
    wrong["subject"]["world"] = "world-b"
    refuses(lambda: scenarios.observed_scope(wrong), "native B cannot bind application A")
    for mode, presence in (("unknown", True), ("mp", True), ("sp", False)):
        wrong = observation()
        wrong["subject"].update(mode=mode, playerPresent=presence)
        refuses(lambda: scenarios.observed_scope(wrong), "caller SP cannot supply a missing native SP player")


def check_wait(work):
    cache = work / "cache"
    path = cache / "Lua/AtlasVerify/report.json"
    path.parent.mkdir(parents=True)
    run = scenarios.Run(work / "state", work, scenarios.Deadline(10, 1))
    run.owner = SimpleNamespace(process=SimpleNamespace(poll=lambda: None))
    def wait(data, written, ticks):
        path.write_text(json.dumps(data))
        os.utime(path, (written, written))
        with mock.patch.object(scenarios.driver, "load", return_value={}), \
                mock.patch.object(scenarios.PROBE, "cache_path", return_value=cache), \
                mock.patch.object(scenarios.driver, "owned", return_value=({}, {})), \
                mock.patch.object(scenarios.time, "monotonic", side_effect=ticks), \
                mock.patch.object(scenarios.time, "sleep", return_value=None), \
                mock.patch.object(run.deadline, "remaining", return_value=10), \
                mock.patch.object(run.deadline, "check", return_value=None):
            return run.wait_observer("report.json", 200)
    value = observation()
    refuses(lambda: wait(value, 150, [0, 0, 0, 20]), "report before final action cutoff must be rejected")
    stale = {**value, "capturedAtMs": 150000}
    refuses(lambda: wait(stale, 201, [0, 0, 0, 20]), "fresh file timestamp cannot disguise an old captured state")
    uninitialized = {**value, "initialized": False}
    refuses(lambda: wait(uninitialized, 201, [0, 0, 0, 20]), "phase label cannot establish initialization")
    data, actual = wait(value, 201, [0, 0])
    require(actual["capturedAtMs"] == 201000, "capture later than final action is admitted")
    tree = ast.parse(Path(scenarios.__file__).read_text())
    leg = next(node for node in ast.walk(tree) if isinstance(node, ast.FunctionDef) and node.name == "leg")
    phase = next(node for node in ast.walk(leg) if isinstance(node, ast.For) and isinstance(node.target, ast.Name) and node.target.id == "phase")
    require(phase.body[0].value.func.attr == "replay" and phase.body[1].value.func.attr == "capture",
            "leg must take its replay-return cutoff before capture")
    require('"actions_only" if scenario == "T14"' in Path(scenarios.__file__).read_text(), "T14 cannot declare a behavioral phase result")


def check_window_readiness(work):
    driver = scenarios.driver
    class InputAdmitted(Exception):
        pass

    def exercise(name, results, *, seconds=60, window=None, pid="12345", owned=True, launch_sha=None, direct=False):
        state = work / ("window-" + name)
        state.mkdir()
        cache = state / "cache"
        (cache / "mods/KnoxAtlas").mkdir(parents=True)
        clock = [1000.0]
        launch = {"started_epoch": 1000.0, "started_monotonic": 1000.0}
        for phase, span in (("optional", 100), ("quit", 110), ("cleanup", 120)):
            launch.update({phase + "_seconds": span, phase + "_epoch": 1000.0 + span, phase + "_monotonic": 1000.0 + span})
        (state / "launch.json").write_text(json.dumps(launch))
        record = {"pid": 12345, "launch_sha256": launch_sha or driver.digest(state / "launch.json")}
        manifest = {"processes": {"client": record}, "observer": False}
        authority, lock, socket = (state / name for name in ("authority", "lock", "socket"))
        authority.write_text("neutral authority")
        authority.chmod(0o600)
        lock.write_text("67890")
        socket.touch()
        display = {"DISPLAY": ":neutral", "XAUTHORITY": str(authority), "authority_identity": [1, 2],
                   "authority_sha256": driver.digest(authority), "lock": str(lock), "lock_identity": [1, 2],
                   "socket": str(socket), "socket_identity": [1, 2], "xvfb": {"pid": 67890}}
        if window is not None:
            display["window"] = window
        (state / "display.json").write_text(json.dumps(display))
        reads = Path.read_bytes
        inputs, searches = [], []
        failures = []
        def native(argv, **kwargs):
            require(not inputs, "no native lookup or readiness retry may follow input admission in this control")
            require(kwargs["check"] is True and kwargs["stdin"] == subprocess.DEVNULL,
                    "the real native boundary must retain checked status and closed stdin")
            if argv == ["xdotool", "search", "--all", "--pid", "12345", "--name", "^Project Zomboid$"]:
                searches.append(clock[0])
                status, out, err = results[min(len(searches) - 1, len(results) - 1)]
            elif argv == ["xdotool", "getwindowpid", "77"]:
                status, out, err = (0, pid + "\n", "") if isinstance(pid, str) else pid
            else:
                raise AssertionError("unexpected native operation " + repr(argv))
            if status:
                failure = subprocess.CalledProcessError(status, argv, output=out, stderr=err)
                failures.append(failure)
                raise failure
            return subprocess.CompletedProcess(argv, status, out, err)
        def command(args, *, owner=False):
            require(owner and args[0] == "launch", "readiness cannot issue an input command")
            run.owner = SimpleNamespace(process=SimpleNamespace(poll=lambda: None), wait=forbidden)
        def replay(actions):
            require(json.loads((state / "display.json").read_text()).get("window") == "77",
                    "input requires a persisted admitted window")
            inputs.append(clock[0])
            raise InputAdmitted()
        with mock.patch.object(driver, "load", return_value=manifest), \
                mock.patch.object(driver.PROBE, "owned_process", return_value=owned), \
                mock.patch.object(driver.PROBE, "validate_artifacts", return_value=None), \
                mock.patch.object(driver.PROBE, "cache_path", return_value=cache), \
                mock.patch.object(driver, "display_server", return_value=None), \
                mock.patch.object(driver, "file_identity", return_value=[1, 2]), \
                mock.patch.object(driver.stat, "S_ISSOCK", return_value=True), \
                mock.patch.object(Path, "read_bytes", lambda path: ("DISPLAY=:neutral\0XAUTHORITY=" + str(authority) + "\0").encode()
                                  if path == Path("/proc/12345/environ") else reads(path)), \
                mock.patch.object(subprocess, "run", side_effect=native) as commands, \
                mock.patch.object(scenarios.time, "time", side_effect=lambda: clock[0]), \
                mock.patch.object(scenarios.time, "monotonic", side_effect=lambda: clock[0]), \
                mock.patch.object(scenarios.time, "sleep", side_effect=lambda span: clock.__setitem__(0, clock[0] + span)):
            run = scenarios.Run(state, state, scenarios.Deadline(seconds, 1))
            with mock.patch.object(run, "command", side_effect=command), mock.patch.object(run, "replay", side_effect=replay):
                try:
                    if direct:
                        driver.owned(state)
                    else:
                        run.leg("first", (), {"enter": []}, [], [], {}, "T18")
                except (InputAdmitted, ValueError, subprocess.CalledProcessError) as failure:
                    result = failure
                else:
                    raise AssertionError("control must reach either refusal or first input admission")
            if not owned or launch_sha:
                require(not commands.called, "stale process or launch must refuse before native discovery")
        return result, searches, inputs, clock[0] - 1000.0, failures

    empty = (1, "", "")
    ready = (0, "77\n", "")
    result, searches, inputs, elapsed, _ = exercise("appears", [empty, ready])
    require(isinstance(result, InputAdmitted) and len(searches) == 2 and inputs == [searches[-1]] and elapsed > 0,
            "an initial zero-match search must retry before the first admitted input, got " + repr(result))
    for seconds, bound in ((60, 30), (20, 20)):
        result, searches, inputs, elapsed, _ = exercise("never-" + str(seconds), [empty], seconds=seconds)
        require(isinstance(result, ValueError) and len(searches) > 1 and not inputs and bound <= elapsed < bound + 0.11,
                "never-ready discovery must refuse input at the original readiness or scenario deadline")
    for name, outputs, options in (("wrong-pid", [ready], {"pid": "54321"}),
                                    ("ambiguous", [(0, "77\n88\n", "")], {}),
                                    ("stale-process", [ready], {"owned": False}),
                                    ("stale-launch", [ready], {"launch_sha": "changed"})):
        result, _, inputs, _, _ = exercise(name, outputs, **options)
        require(isinstance(result, ValueError) and not inputs, "unowned, stale, or ambiguous windows cannot admit input")
    for name, outputs, options in (("auth", [(1, "", "Authorization required\n")], {}),
                                    ("display", [(1, "", "Error: Can't open display\n")], {}),
                                    ("other-status", [(2, "", "")], {}),
                                    ("output-with-failure", [(1, "77\n", "")], {}),
                                    ("lost-window", [empty], {"window": "77", "direct": True}),
                                    ("pid-command-failure", [ready], {"pid": empty})):
        result, _, inputs, elapsed, failures = exercise(name, outputs, **options)
        require(failures and result is failures[-1] and not inputs and elapsed == 0,
                "native diagnostics, other failures, and admitted-window loss must propagate unchanged without retry")


def authority_clause(path):
    tree = ast.parse(path.read_text())
    return next(node for node in ast.walk(tree) if isinstance(node, ast.Try) and node.body and
                any(isinstance(child, ast.Call) and isinstance(child.func, ast.Attribute) and child.func.attr == "unlink"
                    and isinstance(child.func.value, ast.Name) and child.func.value.id == "authority" for child in ast.walk(node.body[0])))


def check_cleanup(work):
    path = work / "authority"
    clause = authority_clause(Path(scenarios.driver.__file__))
    for errors, alive, removed in ((["cleanup failed"], True, False), ([], True, False), ([], False, True)):
        path.write_text("owned neutral resource")
        result = {"cleanup_errors": errors} if errors else {}
        child = SimpleNamespace(poll=lambda: None if alive else 0)
        exec(compile(ast.Module(body=[clause], type_ignores=[]), "actual-driver-authority-cleanup", "exec"),
             {"authority": path, "result": result, "process": child, "xvfb": child})
        require(path.exists() is not removed, "authority deletion must follow proven native child closure")
    resources = [work / name for name in ("authority", "socket", "lock")]
    for path in resources:
        path.write_text("owned neutral resource")
    state = work / "state"
    state.mkdir(exist_ok=True)
    (state / "result.json").write_text(json.dumps({"cleanup_errors": ["identity refused"], "game_reaped": False}))
    run = scenarios.Run(state, work, scenarios.Deadline(1, 1))
    refuses(run.cleanup_native, "unproved native closure must fail")
    require(all(path.exists() for path in resources), "scenario must preserve authority socket and lock after cleanup failure")
    require(not any(isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) and node.func.attr == "unlink"
                    for node in ast.walk(ast.parse(Path(scenarios.__file__).read_text()))), "scenario cannot duplicate native resource deletion")


def check_receipts(work):
    for case in ("T01", "T14", "T18"):
        evidence = work / ("in-process-" + case)
        receipt = scenarios.run_scenario(case, "mp", work / "missing-state", expected=work / "missing-expected",
                                         inputs=work / "missing-inputs", evidence=evidence, seconds=1, cleanup_seconds=1)
        require(receipt["status"] == "blocked" and receipt["requirements"] == {} and receipt["environment"]["tags"] == [],
                "MP must block before launch without subject or requirement tags")
        require(receipt["qualification"]["complete"] is False, "finite evidence must stay incomplete")
        proof = {"path": evidence.name + "/receipt.json", "sha256": scenarios.PROBE.digest(evidence / "receipt.json")}
        _, gaps = scenarios.COMPLETION.read_receipt(proof, work, receipt["runtimeFingerprint"], None,
            {"sources": {}, "evidencePolicy": {"requiredEnvironmentFields": ["build", "platform", "modFingerprint"]}})
        require("Receipt explicitly declares incomplete qualification" in gaps, "strict reader must retain qualification gap")
        require(not (work / "missing-state").exists(), "blocked MP cannot create subject state")
    source = Path(scenarios.__file__).read_text()
    require("subject:normal-player" not in source, "no caller-derived normal player assertion may be emitted")
    require('receipt["context"] = run.legs[0]["observations"][0]["subject"]["mode"]' in source, "positive context must use native observation")
    require('receipt["requirements"]["MEM' not in source, "T14 cannot emit MEM satisfaction")


def check_observer(work):
    cache = work / "observer-cache"
    target = cache / "mods/AtlasVerify"
    shutil.copytree(scenarios.ROOT / "tests/live/fixtures/AtlasVerify", target)
    with mock.patch.object(scenarios.PROBE, "cache_path", return_value=cache):
        scenarios.validate_observer({}, work)
        changed = target / "42/media/lua/client/AtlasVerifySubject.lua"
        changed.write_text(changed.read_text() + "\n")
        refuses(lambda: scenarios.validate_observer({}, work), "a changed installed observer cannot establish reviewed native facts")


def check_version_receipts(work):
    cache = work / "version-cache"
    (cache / "mods").mkdir(parents=True)
    (cache / "mods/default.txt").write_text("mod = KnoxAtlas\nmod = AtlasVerify\n")
    initial = observation()
    scope = initial["storageScope"]
    snapshot = closed(scope, 7)
    baseline = work / "version-baseline.json"
    baseline.write_text(json.dumps(snapshot))
    rules = [{"key": scenarios.readback.digest(scope) + "/settings", "path": ["values", "chosen"],
              "source": "independently chosen seven", "value": 7}]
    manifest = {"archive": "unused-control.zip", "installed_files": {},
                "game_jar_sha256": "3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287"}
    versions = ("42.22.2 3d39148846", "42.22.2", "42.22.20 3d39148846", "42.22.2bogus 3d39148846",
                "42.22.3 3d39148846", "42.22.2 0000000000", "42.22.2 3d39148846 extra",
                " 42.22.2 3d39148846", "42.22.2 3d39148846\n", None, 42)
    for index, version in enumerate(versions):
        evidence = work / ("version-receipt-" + str(index))
        def leg(run, name, phases, inputs, quits, expected, before, scenario):
            observed = {**initial, "path": name + ".observer.json", "applicationFindings": [
                {"expected": 7, "observed": 7, "result": "equal"}]}
            native = {"gameVersion": version, "readOnly": True}
            run.copy_bytes(json.dumps(observed).encode(), observed["path"])
            run.copy_bytes(json.dumps(native).encode(), name + ".native-facts.json")
            run.legs.append({"name": name, "native": native, "observations": [observed], "storageScope": scope})
            return snapshot
        with mock.patch.object(scenarios, "preflight", return_value=(manifest, {}, [], rules, {})), \
                mock.patch.object(scenarios, "validate_observer", return_value=None), \
                mock.patch.object(scenarios.PROBE, "cache_path", return_value=cache), \
                mock.patch.object(scenarios.COMPLETION, "package_identity", return_value="control-package"), \
                mock.patch.object(scenarios.readback, "capture_state", return_value={"artifact": str(baseline)}), \
                mock.patch.object(scenarios.Run, "leg", new=leg):
            receipt = scenarios.run_scenario("T18", "sp", work / "unused-state", expected=work / "unused-expected",
                                             inputs=work / "unused-inputs", evidence=evidence, seconds=5, cleanup_seconds=1)
        saved = json.loads((evidence / "receipt.json").read_text())
        require(saved == receipt and receipt["qualification"]["complete"] is False,
                "version admission must preserve the persisted incomplete receipt contract")
        require(all(item["native"]["gameVersion"] == version for item in saved["observations"]),
                "receipt observations must preserve the complete native version without normalization")
        if index == 0:
            require(receipt["status"] == "partial" and receipt["environment"]["build"] == "42.22.2 Stable",
                    "the recorded stock 42.22.2 revision must reach partial receipt completion")
            execution = json.loads((evidence / "execution.json").read_text())
            require(all(item["native"]["gameVersion"] == "42.22.2 3d39148846" for item in execution["legs"]),
                    "execution evidence must retain the complete observed stock version")
        else:
            require(receipt["status"] == "blocked" and receipt["requirements"] == {} and receipt["environment"]["tags"] == [],
                    "a short, different, malformed, or absent native version cannot establish the pinned build")
            require(not (evidence / "execution.json").exists(), "a refused version cannot emit admitted execution evidence")


def main():
    if sys.platform != "linux" or ctypes.CDLL(None, use_errno=True).prctl(36, 1, 0, 0, 0) != 0:
        raise SystemExit("Linux child-subreaper ownership is required")
    with tempfile.TemporaryDirectory(prefix="finite-boundaries-", dir=Path.home()) as temporary:
        work = Path(temporary) / "app-verification/KnoxAtlas/controls"
        work.mkdir(parents=True)
        check_cli(work)
        check_readback(work)
        check_journals(work)
        check_commands(work)
        with mock.patch.object(subprocess, "Popen", side_effect=forbidden), \
                mock.patch.object(os, "kill", side_effect=forbidden), mock.patch.object(os, "killpg", side_effect=forbidden), \
                mock.patch.object(scenarios.PROBE, "process_identity", side_effect=forbidden), \
                mock.patch.object(scenarios.PROBE, "active_cache", side_effect=forbidden):
            check_scope()
            check_wait(work)
            check_window_readiness(work)
            check_cleanup(work)
            check_receipts(work)
            check_observer(work)
            check_version_receipts(work)
    print(json.dumps({"status": "pass", "liveGame": "not_run", "positiveClientReceipts": 0,
                      "checks": ["blocked CLI and immutable receipts", "independent native-format readback", "journal admission", "neutral Python ownership", "same observed scope and restored values", "after-final-action capture", "bounded owned-window startup discovery", "native cleanup preservation", "native-derived subject and blocked MP", "exact native version receipt admission"],
                      "affinity": sorted(os.sched_getaffinity(0)), "coreLimits": list(resource.getrlimit(resource.RLIMIT_CORE))}))


if __name__ == "__main__":
    main()
