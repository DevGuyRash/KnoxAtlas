#!/usr/bin/env python3
"""Check full-PRD traceability separately from build and compatibility checks."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess


ROOT = Path(__file__).resolve().parents[1]
REGISTER = ROOT / "tests/acceptance/coverage.json"
STATES = {"unverified", "verified", "blocked"}
CONTEXTS = {"domain", "native", "sp", "mp"}
SETTING_FACETS = {"default", "change", "invalid", "persist", "reset", "unsupported"}


def requirements():
    rows = {}
    for line in (ROOT / "PRD.md").read_text(encoding="utf-8").splitlines():
        match = re.match(r"\| \*\*([A-Z]+-\d+)\*\* \| (.*?) \| (.*?) \| (.*?) \|", line)
        if match:
            identifier, name, condition, suites = match.groups()
            if identifier in rows:
                raise ValueError("Duplicate PRD requirement " + identifier)
            rows[identifier] = {"name": name, "condition": condition, "suites": suites}
    if not rows:
        raise ValueError("The PRD contains no normative requirement register")
    return rows


def settings():
    lua = shutil.which("lua5.1")
    if not lua:
        raise ValueError("lua5.1 is required to read the shipped settings schema")
    source = "local s=dofile(arg[1]); for _,v in ipairs(s.schema) do print(v.key) end"
    result = subprocess.run([lua, "-",
                             str(ROOT / "Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Settings.lua")],
                            input=source, cwd=ROOT, text=True, capture_output=True, timeout=15, check=True)
    keys = result.stdout.splitlines()
    if not keys or len(keys) != len(set(keys)) or any(not re.fullmatch(r"[a-zA-Z]+\.[a-zA-Z]+", key) for key in keys):
        raise ValueError("Invalid or duplicate shipped setting keys")
    return keys


def runtime_fingerprint():
    digest = hashlib.sha256()
    for path in sorted((ROOT / "Contents").rglob("*")):
        if path.is_file():
            digest.update(path.relative_to(ROOT).as_posix().encode("utf-8") + b"\0")
            digest.update(hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


def initialize(path, ids, keys):
    if path.exists():
        raise ValueError("Refusing to overwrite an existing coverage register")
    value = {"schema": 1, "requirements": {key: {"state": "unverified", "contexts": {}, "evidence": []} for key in ids},
             "settings": {key: {"state": "unverified", "contexts": {}, "evidence": []} for key in keys}}
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def check_register(value, ids, keys, evidence_root, fingerprint):
    if value.get("schema") != 1:
        raise ValueError("Unsupported coverage register schema")
    counts = {}
    pending = {}
    for group, expected in (("requirements", ids), ("settings", keys)):
        entries = value.get(group)
        if not isinstance(entries, dict) or set(entries) != set(expected):
            missing = sorted(set(expected) - set(entries or {}))
            extra = sorted(set(entries or {}) - set(expected))
            raise ValueError(f"{group} register drift: missing={missing}, extra={extra}")
        counts[group] = dict.fromkeys(sorted(STATES), 0)
        pending[group] = []
        for identifier, row in entries.items():
            state = row.get("state") if isinstance(row, dict) else None
            if state not in STATES:
                raise ValueError(f"Invalid completion state for {identifier}")
            proofs = row.get("evidence")
            if not isinstance(proofs, list):
                raise ValueError(f"Missing evidence list for {identifier}")
            if state == "blocked" and not row.get("reason"):
                raise ValueError(f"Blocked requirement needs a concrete reason: {identifier}")
            if state == "verified":
                if not evidence_root or not proofs:
                    raise ValueError(f"Verified requirement needs current artifact evidence: {identifier}")
                contexts = row.get("contexts")
                if not isinstance(contexts, dict) or not contexts or not set(contexts).issubset(CONTEXTS) or not all(contexts.values()):
                    raise ValueError(f"Verified condition needs justified verification contexts: {identifier}")
                observed_contexts = set()
                facets = set()
                for proof in proofs:
                    relative = Path(proof["path"])
                    path = (evidence_root / relative).resolve()
                    if relative.is_absolute() or not path.is_relative_to(evidence_root):
                        raise ValueError(f"Evidence escapes its root: {identifier}")
                    data = path.read_bytes()
                    if hashlib.sha256(data).hexdigest() != proof["sha256"]:
                        raise ValueError(f"Evidence changed after review: {identifier}")
                    receipt = json.loads(data)
                    if not isinstance(receipt, dict) or receipt.get("runtimeFingerprint") != fingerprint:
                        raise ValueError(f"Evidence describes different runtime files: {identifier}")
                    context = receipt.get("context")
                    if context not in CONTEXTS:
                        raise ValueError(f"Evidence needs its actual verification context: {identifier}")
                    observed_contexts.add(context)
                    results = receipt.get(group)
                    result = results.get(identifier) if isinstance(results, dict) else None
                    assertions = result.get("assertions") if isinstance(result, dict) else None
                    if not isinstance(assertions, list) or not assertions or result.get("status") != "pass":
                        raise ValueError(f"Evidence does not pass this condition: {identifier}")
                    for assertion in assertions:
                        if not isinstance(assertion, dict) or not assertion.get("name") or "expected" not in assertion or "actual" not in assertion or assertion.get("passed") is not True:
                            raise ValueError(f"Failed or incomplete observed assertion: {identifier}")
                        if json.dumps(assertion["actual"], sort_keys=True, allow_nan=False) != json.dumps(assertion["expected"], sort_keys=True, allow_nan=False):
                            raise ValueError(f"Failed or incomplete observed assertion: {identifier}")
                        if assertion.get("facet") in SETTING_FACETS:
                            facets.add(assertion["facet"])
                if not set(contexts).issubset(observed_contexts):
                    raise ValueError(f"Evidence misses required verification contexts: {identifier}")
                if group == "settings" and facets != SETTING_FACETS:
                    raise ValueError(f"Setting misses default/change/invalid/persist/reset/unsupported evidence: {identifier}")
            else:
                pending[group].append(identifier)
            counts[group][state] += 1
    return {"schema": 1, "complete": not any(pending.values()), "counts": counts,
            "pending": pending, "runtimeFingerprint": fingerprint,
            "scope": "Original PRD with the user changes recorded in docs/approved-scope.md. Compatibility checks alone do not establish completion."}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--register", type=Path, default=REGISTER)
    parser.add_argument("--initialize", action="store_true")
    parser.add_argument("--evidence-root", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--release", action="store_true", help="fail unless every requirement and shipped setting has current passing evidence")
    args = parser.parse_args()
    try:
        ids, keys = requirements(), settings()
        if args.initialize:
            initialize(args.register, ids, keys)
        evidence_root = args.evidence_root.expanduser().resolve() if args.evidence_root else None
        report = check_register(json.loads(args.register.read_text(encoding="utf-8")), ids, keys,
                                evidence_root, runtime_fingerprint())
        if args.output:
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(json.dumps({"complete": report["complete"], "counts": report["counts"]}, indent=2))
        return 0 if not args.release or report["complete"] else 1
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as failure:
        parser.exit(2, str(failure) + "\n")


if __name__ == "__main__":
    raise SystemExit(main())
