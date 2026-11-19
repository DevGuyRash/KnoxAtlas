"""Publish a bounded receipt without publishing the verification report itself."""

import hashlib
import json
import os
from pathlib import Path
import re
import sys


MAX_REPORT_BYTES = 1024 * 1024
MAX_CHECKS = 128
CHECK_STATES = ("pass", "fail", "timeout")
SCOPE_STATES = (*CHECK_STATES, "requested", "not_run")
STEP_STATES = ("success", "failure", "cancelled", "skipped")


def matching(value, pattern):
    return value if isinstance(value, str) and re.fullmatch(pattern, value) else None


def read_report(path):
    try:
        with path.open("rb") as source:
            raw = source.read(MAX_REPORT_BYTES + 1)
        if len(raw) <= MAX_REPORT_BYTES:
            report = json.loads(raw)
            if isinstance(report, dict) and type(report.get("schema")) is int and report["schema"] == 1:
                return report, hashlib.sha256(raw).hexdigest()
    except (OSError, ValueError, RecursionError):
        pass
    return {}, None


def receipt(path, env):
    report, digest = read_report(path)
    rows = report.get("checks")
    rows = rows if isinstance(rows, list) else []
    checks = []
    for row in rows[:MAX_CHECKS]:
        row = row if isinstance(row, dict) else {}
        name = matching(row.get("name"), r"[a-zA-Z][a-zA-Z0-9_-]{0,63}")
        state = row.get("status")
        checks.append({"name": name or "(unavailable)", "status": state if state in CHECK_STATES else "unknown"})

    scope = {name: report[name] if report.get(name) in SCOPE_STATES else "unknown"
             for name in ("nativeEngine", "liveGame")}
    package = report.get("package")
    package = package if isinstance(package, dict) else {}
    archive_digest = matching(package.get("archiveSha256"), r"[0-9a-f]{64}")

    verification = env.get("VERIFY_STEP_OUTCOME")
    status = report.get("status")
    if status not in ("pass", "fail"):
        status = "unknown"
    if status == "pass":
        names = [check["name"] for check in checks]
        complete = (
            verification == "success"
            and archive_digest
            and "unknown" not in scope.values()
            and len(rows) == len(checks)
            and names[:2] == ["build", "package-contract"]
            and names[-1:] == ["source-stability"]
            and len(set(names)) == len(names)
            and all(check["status"] == "pass" and check["name"] != "(unavailable)" for check in checks)
        )
        if not complete:
            status = "unknown"

    upload = env.get("VERIFY_UPLOAD_OUTCOME")
    artifact_id = matching(env.get("VERIFY_ARTIFACT_ID"), r"[1-9][0-9]{0,19}") if upload == "success" else None
    return {
        "schema": 1,
        "commit": matching(env.get("GITHUB_SHA"), r"[0-9a-f]{40}"),
        "runId": matching(env.get("GITHUB_RUN_ID"), r"[1-9][0-9]{0,19}"),
        "runAttempt": matching(env.get("GITHUB_RUN_ATTEMPT"), r"[1-9][0-9]{0,9}"),
        "verifierStep": verification if verification in STEP_STATES else "unknown",
        "verification": status,
        "reportSha256": digest,
        "archiveSha256": archive_digest,
        "checks": checks,
        "omittedChecks": len(rows) - len(checks),
        **scope,
        "uploadOutcome": upload if upload in STEP_STATES else "unknown",
        "artifactId": artifact_id,
    }


def summary(result):
    label = {
        "commit": "Commit", "runId": "Run ID", "runAttempt": "Run attempt",
        "verifierStep": "Verifier step", "verification": "Portable report result",
        "nativeEngine": "Native engine evidence", "liveGame": "Live game evidence",
        "reportSha256": "Report SHA-256", "archiveSha256": "Archive SHA-256",
        "uploadOutcome": "Artifact upload step",
    }
    lines = ["## KnoxAtlas verification receipt", ""]
    lines += [f"- {title}: `{result[field] or 'unavailable'}`" for field, title in label.items()]
    if result["artifactId"]:
        lines.append(f"- Downloadable evidence: upload reported artifact ID `{result['artifactId']}`.")
    elif result["uploadOutcome"] in ("failure", "skipped", "cancelled"):
        lines.append("- Downloadable evidence: not retained by this upload step.")
    else:
        lines.append("- Downloadable evidence: retention unconfirmed.")
    lines += ["", "This receipt is not a downloadable evidence bundle or a gameplay qualification.", ""]
    if result["checks"]:
        lines += ["| Reported check | Outcome |", "| --- | --- |"]
        lines += [f"| `{check['name']}` | {check['status']} |" for check in result["checks"]]
    else:
        lines.append("No check results available.")
    if result["omittedChecks"]:
        lines += ["", f"{result['omittedChecks']} additional report rows omitted."]
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    result = receipt(Path(sys.argv[1]), os.environ)
    print("KNOXATLAS_CI_RECEIPT " + json.dumps(result, separators=(",", ":")), flush=True)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as output:
        output.write(summary(result))
