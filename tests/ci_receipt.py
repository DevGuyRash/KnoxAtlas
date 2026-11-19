"""Exercise the same reporter invocation used by Actions."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


RENDERER = Path(__file__).resolve().parents[1] / "tools/ci_receipt.py"


class ReceiptTest(unittest.TestCase):
    def render(self, raw=None, upload="failure", artifact="123", verify="success"):
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / "report.json"
            summary = Path(directory) / "summary.md"
            if raw is not None:
                report.write_bytes(raw)
            env = dict(os.environ, GITHUB_STEP_SUMMARY=str(summary), GITHUB_SHA="a" * 40,
                       GITHUB_RUN_ID="456", GITHUB_RUN_ATTEMPT="2", VERIFY_UPLOAD_OUTCOME=upload,
                       VERIFY_ARTIFACT_ID=artifact, VERIFY_STEP_OUTCOME=verify)
            completed = subprocess.run([sys.executable, str(RENDERER), str(report)], env=env,
                                       capture_output=True, text=True, check=True)
            self.assertEqual(completed.stderr, "")
            prefix, payload = completed.stdout.split(" ", 1)
            self.assertEqual(prefix, "KNOXATLAS_CI_RECEIPT")
            return json.loads(payload), summary.read_text()

    def passing_report(self):
        return {"schema": 1, "status": "pass", "nativeEngine": "not_run",
                "liveGame": "not_run", "package": {"archiveSha256": "b" * 64},
                "checks": [{"name": name, "status": "pass"}
                           for name in ("build", "package-contract", "domain-example", "source-stability")]}

    def test_pass_with_failed_upload(self):
        raw = json.dumps(self.passing_report()).encode()
        result, summary = self.render(raw)
        self.assertEqual(result["verification"], "pass")
        self.assertEqual(result["reportSha256"], hashlib.sha256(raw).hexdigest())
        self.assertEqual(result["archiveSha256"], "b" * 64)
        self.assertEqual((result["commit"], result["runId"], result["runAttempt"]), ("a" * 40, "456", "2"))
        self.assertEqual((result["nativeEngine"], result["liveGame"]), ("not_run", "not_run"))
        self.assertEqual(result["uploadOutcome"], "failure")
        self.assertIsNone(result["artifactId"])
        self.assertIn("not retained by this upload step", summary)

    def test_incomplete_pass_report_is_unknown(self):
        for field in ("package", "nativeEngine", "liveGame", "checks"):
            with self.subTest(missing=field):
                report = self.passing_report()
                del report[field]
                result, _ = self.render(json.dumps(report).encode())
                self.assertEqual(result["verification"], "unknown")
        report = self.passing_report()
        report["checks"] = report["checks"][:1]
        result, _ = self.render(json.dumps(report).encode())
        self.assertEqual(result["verification"], "unknown")

    def test_pass_report_cannot_override_step_outcome(self):
        raw = json.dumps(self.passing_report()).encode()
        for outcome in ("failure", "skipped", "cancelled", ""):
            with self.subTest(outcome=outcome):
                result, _ = self.render(raw, verify=outcome)
                self.assertEqual(result["verification"], "unknown")
                self.assertEqual(result["verifierStep"], outcome or "unknown")

    def test_failure_and_successful_upload(self):
        result, summary = self.render(
            b'{"schema":1,"status":"fail","nativeEngine":"requested","liveGame":"not_run",'
            b'"checks":[{"name":"build","status":"timeout"}]}',
            upload="success", verify="failure")
        self.assertEqual(result["verification"], "fail")
        self.assertEqual(result["verifierStep"], "failure")
        self.assertEqual(result["nativeEngine"], "requested")
        self.assertEqual(result["checks"], [{"name": "build", "status": "timeout"}])
        self.assertEqual(result["artifactId"], "123")
        self.assertIn("upload reported artifact ID `123`", summary)

    def test_missing_malformed_and_oversize(self):
        for raw in (None, b'{"schema":1,', b'{"schema":true}', b' ' * (1024 * 1024 + 1)):
            with self.subTest(size=len(raw) if raw is not None else None):
                result, summary = self.render(raw, upload="skipped", verify="skipped")
                self.assertEqual(result["verification"], "unknown")
                self.assertEqual(result["liveGame"], "unknown")
                self.assertIsNone(result["reportSha256"])
                self.assertIn("No check results available", summary)

    def test_missing_status_and_hostile_fields(self):
        secret = "/private/alice/token\n::error::hidden"
        raw = json.dumps({"schema": 1, "status": "pass", "nativeEngine": {},
                          "evidence": secret, "liveGame": secret,
                          "checks": [{"name": secret, "log": secret, "error": secret}]}).encode()
        result, summary = self.render(raw, upload="success", artifact=secret)
        self.assertEqual(result["checks"], [{"name": "(unavailable)", "status": "unknown"}])
        self.assertEqual(result["verification"], "unknown")
        self.assertEqual(result["nativeEngine"], "unknown")
        self.assertEqual(result["liveGame"], "unknown")
        self.assertNotIn("/private", json.dumps(result) + summary)
        self.assertNotIn("::error::", json.dumps(result) + summary)
        self.assertIn("retention unconfirmed", summary)

    def test_caps_check_rows(self):
        raw = json.dumps({"schema": 1, "checks": [{"name": "x" * 64, "status": "pass"}] * 200}).encode()
        result, summary = self.render(raw)
        self.assertEqual(len(result["checks"]), 128)
        self.assertEqual(result["omittedChecks"], 72)
        self.assertLess(len(summary.encode()), 16 * 1024)
        self.assertLess(len(json.dumps(result).encode()), 16 * 1024)


if __name__ == "__main__":
    unittest.main()
