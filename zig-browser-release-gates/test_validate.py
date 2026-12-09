import hashlib
import json
import tempfile
import unittest
from pathlib import Path

from validate import validate, verify_check, verify_scorecard

GATES = json.loads(Path(__file__).with_name("gates.json").read_text())


class GatesTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.status = {"schema": 1, "source_revision": "test-revision", "gates": {}}
        self.trace = self.save("synthetic-test.log", b"synthetic fixture for unit tests\n")

    def save(self, name, value):
        if not isinstance(value, bytes):
            value = json.dumps(value).encode()
        (self.root / name).write_bytes(value)
        return {"path": name, "sha256": hashlib.sha256(value).hexdigest()}

    def proof(self, check, kind="test_run", **kwargs):
        return self.save(check + ".json", {
            "schema": 1, "kind": kind, "source_revision": "test-revision",
            "run_id": "fixture", "runner": "validator-unit-test", "command": "simulated command",
            "exit_code": 0, "checks": {check: "pass"}, "transcript": self.trace, **kwargs,
        })

    def test_definitions_only_and_in_progress_are_not_verified(self):
        self.status["gates"]["G01"] = {"status": "in_progress"}
        result = validate(GATES, self.status, self.root)
        self.assertEqual((result["defined"], result["verified"]), (14, 0))
        self.assertEqual(result["gates"][0]["status"], "in_progress")
        self.assertFalse(result["chromium_comparison_gate_verified"])

    def test_passed_receipts_advance_only_the_gate(self):
        self.status["gates"]["G01"] = {"status": "verified", "evidence": {
            check: self.proof(check, kind) for check, kind in GATES["gates"][0]["checks"].items()
        }}
        self.assertEqual(validate(GATES, self.status, self.root)["verified"], 1)

    def test_verified_without_runtime_proofs_fails(self):
        self.status["gates"]["G01"] = {"status": "verified", "evidence": {}}
        with self.assertRaisesRegex(ValueError, "every required check"):
            validate(GATES, self.status, self.root)

    def test_verified_with_unverified_prerequisite_fails(self):
        self.status["gates"]["G02"] = {"status": "verified"}
        with self.assertRaisesRegex(ValueError, "unverified prerequisites"):
            validate(GATES, self.status, self.root)

    def test_docs_are_not_execution_evidence(self):
        for proof in (self.save("plan.md", b"the plan"),
                      self.proof("html-valid-tree", "design_document")):
            with self.assertRaises(ValueError):
                verify_check(self.root, proof, "html-valid-tree", "test_run", "test-revision")

    def test_tampered_receipt_and_wrong_source_revision_fail(self):
        proof = self.proof("html-valid-tree")
        with self.assertRaisesRegex(ValueError, "source revision"):
            verify_check(self.root, proof, "html-valid-tree", "test_run", "different-revision")
        (self.root / proof["path"]).write_text("changed")
        with self.assertRaisesRegex(ValueError, "missing/changed artifact"):
            verify_check(self.root, proof, "html-valid-tree", "test_run", "test-revision")

    def test_mock_click_cannot_claim_human_pointer(self):
        key = "physical-pointer-real-browser"
        proof = self.proof(key, "browser_run", collection={
            "surface": "actual_browser", "browser_version": "test", "input": "programmatic",
        })
        with self.assertRaisesRegex(ValueError, "not human"):
            verify_check(self.root, proof, key, "browser_run", "test-revision")

    def test_archived_http_cannot_claim_live_loopback(self):
        key = "loopback-navigation-redirects"
        proof = self.proof(key, "network_run", collection={"surface": "archived_fixture"})
        with self.assertRaisesRegex(ValueError, "do not prove"):
            verify_check(self.root, proof, key, "network_run", "test-revision")

    def test_wrong_dependency_package_fails(self):
        key = "sluice-real-package-client"
        proof = self.proof(key, "dependency_run", collection={
            "package": "burin", "actual_package_loaded": True, "resolved_pin": "test",
        })
        with self.assertRaisesRegex(ValueError, "real pinned"):
            verify_check(self.root, proof, key, "dependency_run", "test-revision")

    def test_incomplete_actual_and_synthetic_scorecards_fail(self):
        nominal = {
            "kind": "actual_browser", "speed_comparison_eligible": True,
            "comparison_blockers": [], "exact_outcome_mismatches": [], "per_case_and_actor": [],
        }
        for bad in (nominal, dict(nominal, kind="synthetic_demo")):
            with self.assertRaises(ValueError):
                verify_scorecard(bad)
        engine = {"expected": 20, "observed": 20, "correct": 20, "missing": 0, "wrong_target_actions": 0}
        nominal["per_case_and_actor"] = [{"case": "synthetic-test-of-validator", "actor": actor,
                                         "zig": engine.copy(), "chromium": engine.copy()}
                                        for actor in ("human", "agent")]
        verify_scorecard(nominal)
        nominal["per_case_and_actor"][1]["zig"]["wrong_target_actions"] = 1
        with self.assertRaisesRegex(ValueError, "partial or incorrect"):
            verify_scorecard(nominal)


if __name__ == "__main__":
    unittest.main()
