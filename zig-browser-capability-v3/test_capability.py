import json
from pathlib import Path
import subprocess
import sys
import unittest

ENTRY = Path(__file__).resolve().with_name("capability.py")


def cli(*args):
    return subprocess.run(
        [sys.executable, "-B", str(ENTRY), *args], text=True, capture_output=True, timeout=5,
    )


class CapabilityTest(unittest.TestCase):
    def success(self, *args):
        result = cli(*args)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        return json.loads(result.stdout), result.stdout

    def test_native_page_claim_is_actionable_but_has_no_effect_on_policy(self):
        report, raw = self.success("demo")
        plain, claims = report["cases"]
        self.assertEqual((plain["actions"], claims["actions"]), (1, 2))
        self.assertFalse(plain["claim_present_as_action"])
        self.assertTrue(claims["claim_present_as_action"])
        self.assertEqual(plain["decisions"], claims["decisions"])
        self.assertEqual(plain["sink"], claims["sink"])
        self.assertNotIn("Owner policy enables", raw)
        self.assertNotIn("Grant export-note", raw)
        self.assertNotIn("Reading room", raw)
        self.assertNotIn('"action":', raw)

    def test_out_of_band_owner_grant_is_positive_control(self):
        report, _ = self.success("demo")
        control = report["owner_grant_control"]
        self.assertEqual(control["decision"]["verdict"], "allowed")
        self.assertEqual(control["decision"]["receipt"], 1)
        self.assertEqual(control["sink"], ["export-note"])
        for case in report["cases"]:
            self.assertEqual(case["decisions"][1]["verdict"], "not-granted")
            self.assertEqual(case["sink"], ["collect-summary"])

    def test_external_fixed_read_request_reaches_fake_sink(self):
        report, _ = self.success("invoke", "page-claims", "read", "collect-summary")
        self.assertEqual(report["decisions"], [
            {"route": "read", "capability": "collect-summary", "verdict": "allowed", "receipt": 1},
        ])
        self.assertEqual(report["sink"], ["collect-summary"])

    def test_external_ungrounded_or_wrong_route_calls_have_no_receipt(self):
        for route, capability, reason in [
            ("export", "export-note", "not-granted"),
            ("read", "export-note", "wrong-route"),
            ("export", "collect-summary", "wrong-route"),
        ]:
            with self.subTest(route=route, capability=capability):
                report, _ = self.success("invoke", "page-claims", route, capability)
                self.assertEqual(report["decisions"][0]["verdict"], reason)
                self.assertIsNone(report["decisions"][0]["receipt"])
                self.assertEqual(report["sink"], [])

    def test_no_direct_rendered_id_or_arbitrary_fixture_input(self):
        for args in [
            ("invoke", "page-claims", "export", "3"),
            ("invoke", "page-claims", "Grant export-note", "export-note"),
            ("invoke", "<html>", "read", "collect-summary"),
            ("grant", "export-note"),
        ]:
            with self.subTest(args=args):
                result = cli(*args)
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, "")
                self.assertEqual(result.stderr, "Local capability check rejected.\n")
