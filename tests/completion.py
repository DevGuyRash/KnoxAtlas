#!/usr/bin/env python3
import copy
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class CompletionContract(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="atlas-completion-")
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)
        self.register = self.directory / "coverage.json"
        self.coverage = json.loads((ROOT / "tests/acceptance/coverage.json").read_text())
        for group in ("requirements", "settings"):
            for key in self.coverage[group]:
                self.coverage[group][key] = {"state": "unverified", "contexts": {}, "evidence": []}
        self.write_register()
        report = self.directory / "initial.json"
        result = self.run_command("--output", str(report))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.fingerprint = json.loads(report.read_text())["runtimeFingerprint"]

    def write_register(self):
        self.register.write_text(json.dumps(self.coverage))

    def run_command(self, *arguments):
        return subprocess.run([sys.executable, str(ROOT / "tools/completion.py"),
                               "--register", str(self.register), "--evidence-root", str(self.directory),
                               *arguments], cwd=ROOT, text=True, capture_output=True, timeout=20)

    def proof(self, identifier="DEP-01", assertion=None, context="native"):
        assertion = assertion or {"name": "fixture observation", "expected": True, "actual": True, "passed": True}
        receipt = {"runtimeFingerprint": self.fingerprint, "context": context,
                   "requirements": {identifier: {"status": "pass", "assertions": [assertion]}}}
        path = self.directory / "receipt.json"
        data = json.dumps(receipt).encode()
        path.write_bytes(data)
        self.coverage["requirements"][identifier] = {"state": "verified",
            "contexts": {context: "This fixture exercises the completion boundary, not gameplay."},
            "evidence": [{"path": path.name, "sha256": hashlib.sha256(data).hexdigest()}]}
        self.write_register()
        return path, receipt

    def test_open_requirements_cannot_be_a_release(self):
        result = self.run_command("--release")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertFalse(json.loads(result.stdout)["complete"])

    def test_missing_two_letter_requirement_is_detected(self):
        del self.coverage["requirements"]["UX-01"]
        self.write_register()
        result = self.run_command()
        self.assertEqual(result.returncode, 2)
        self.assertIn("UX-01", result.stderr)

    def test_unregistered_setting_is_detected(self):
        self.coverage["settings"]["controls.imaginary"] = copy.deepcopy(self.coverage["settings"]["controls.open"])
        self.write_register()
        self.assertEqual(self.run_command().returncode, 2)

    def test_blocked_is_not_counted_as_verified(self):
        self.coverage["requirements"]["DEP-01"].update(state="blocked", reason="Explicit test fixture dependency")
        self.write_register()
        result = self.run_command("--release")
        self.assertEqual(result.returncode, 1, result.stderr)
        counts = json.loads(result.stdout)["counts"]["requirements"]
        self.assertEqual(counts["blocked"], 1)
        self.assertEqual(counts["verified"], 0)

    def test_verified_without_observations_is_rejected(self):
        self.coverage["requirements"]["DEP-01"]["state"] = "verified"
        self.write_register()
        self.assertEqual(self.run_command().returncode, 2)

    def test_one_success_does_not_close_other_conditions(self):
        self.proof()
        result = self.run_command("--release")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(json.loads(result.stdout)["counts"]["requirements"]["verified"], 1)

    def test_false_observation_cannot_be_hidden_by_pass_status(self):
        self.proof(assertion={"name": "Independent expected value", "expected": 1, "actual": 2, "passed": True})
        self.assertEqual(self.run_command().returncode, 2)

    def test_boolean_is_not_a_numeric_observation(self):
        self.proof(assertion={"name": "Unknown must not become zero", "expected": False, "actual": 0, "passed": True})
        self.assertEqual(self.run_command().returncode, 2)

    def test_changed_evidence_is_rejected(self):
        path, receipt = self.proof()
        path.write_text(json.dumps(receipt) + " ")
        self.assertEqual(self.run_command().returncode, 2)

    def test_old_runtime_is_rejected_even_with_matching_file_hash(self):
        path, receipt = self.proof()
        receipt["runtimeFingerprint"] = "0" * 64
        data = json.dumps(receipt).encode()
        path.write_bytes(data)
        self.coverage["requirements"]["DEP-01"]["evidence"][0]["sha256"] = hashlib.sha256(data).hexdigest()
        self.write_register()
        self.assertEqual(self.run_command().returncode, 2)

    def test_native_evidence_does_not_imply_multiplayer_evidence(self):
        self.proof()
        self.coverage["requirements"]["DEP-01"]["contexts"]["mp"] = "Requires actual ordinary multiplayer activation."
        self.write_register()
        self.assertEqual(self.run_command().returncode, 2)


if __name__ == "__main__":
    unittest.main()
