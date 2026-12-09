import html
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from urllib.parse import unquote

import compare


CASE = {"id": "small", "html": "<button>A &amp; B</button>", "expected": [["A & B", True]]}


class ComparisonTests(unittest.TestCase):
    def test_zig_uses_actual_snapshot_subcommand_and_shared_bytes(self):
        observation = {"schema": 1, "generation": 1,
                       "nodes": [{"kind": "button", "text": "A & B", "disabled": False, "action": 2}]}
        with patch.object(compare, "execute", return_value=json.dumps(observation)) as run:
            self.assertEqual(compare.zig_rows("zig", CASE["html"], 4), CASE["expected"])
        run.assert_called_once_with(["zig", "snapshot"], payload=CASE["html"].encode(), timeout=4)

    def test_missing_positive_action_id_fails_closed(self):
        meaningless = {"schema": 1, "generation": 1,
                       "nodes": [{"kind": "button", "text": "A & B", "disabled": False, "action": None}]}
        with patch.object(compare, "execute", return_value=json.dumps(meaningless)):
            with self.assertRaisesRegex(ValueError, "positive ID"):
                compare.zig_rows("zig", CASE["html"], 4)

    def test_chromium_passes_offline_page_and_reconstructs_escaped_dom_result(self):
        encoded = html.escape(json.dumps(CASE["expected"]))
        observation = f'<pre id="local-projection-observation">{encoded}</pre>'
        with patch.object(compare, "execute", return_value=observation) as run:
            self.assertEqual(compare.chromium_rows("chrome", CASE["html"], 4), CASE["expected"])
        argv = run.call_args.args[0]
        self.assertIn(CASE["html"], unquote(argv[-1]))
        self.assertTrue(argv[-1].startswith("data:text/html;"))
        self.assertNotIn("--no-sandbox", argv)
        self.assertTrue(any(arg.startswith("--user-data-dir=") for arg in argv))

    def test_invalid_chromium_observations_are_not_semantic_mismatches(self):
        for output in ["<html></html>",
                       '<pre id="local-projection-observation">[["A",1]]</pre>',
                       '<pre id="local-projection-observation">[]</pre>' * 2]:
            with self.subTest(output=output), patch.object(compare, "execute", return_value=output):
                with self.assertRaises(ValueError):
                    compare.chromium_rows("chrome", CASE["html"], 4)

    def test_missing_and_timed_out_driver_have_distinct_statuses(self):
        with patch.object(compare, "zig_rows", return_value=CASE["expected"]), \
             patch.object(compare, "chromium_rows", side_effect=subprocess.TimeoutExpired("chrome", 1)):
            unavailable = compare.collect([CASE], "zig", None, 1)
            timeout = compare.collect([CASE], "zig", "chrome", 1)
        self.assertEqual(unavailable["cases"][0]["chromium"]["status"], "unavailable")
        self.assertEqual(timeout["cases"][0]["chromium"], {"status": "error", "reason": "driver timeout"})
        self.assertIsNone(timeout["ratio"])

    def test_same_wrong_result_is_never_a_correct_pair(self):
        with patch.object(compare, "zig_rows", return_value=[]), \
             patch.object(compare, "chromium_rows", return_value=[]):
            report = compare.collect([CASE], "zig", "chrome", 1)
        self.assertEqual(report["paired_correct"], 0)
        self.assertFalse(report["paired_complete"])
        self.assertEqual(report["cases"][0]["zig"]["status"], "mismatch")
        self.assertEqual(report["cases"][0]["chromium"]["status"], "mismatch")

    def test_cli_explicit_bad_drivers_reports_error_and_incomplete_exit(self):
        with tempfile.TemporaryDirectory() as directory:
            missing = str(Path(directory) / "missing")
            result = subprocess.run([
                sys.executable, "-B", str(Path(compare.__file__).resolve()),
                "--zig", missing, "--chromium", missing,
            ], capture_output=True, check=False, text=True)
        self.assertEqual(result.returncode, 2, result.stderr)
        data = json.loads(result.stdout)
        self.assertFalse(data["paired_complete"])
        self.assertIsNone(data["ratio"])
        self.assertTrue(all(row["zig"]["status"] == row["chromium"]["status"] == "error"
                            for row in data["cases"]))

    def test_full_semantic_pair_still_has_no_performance_ratio(self):
        with patch.object(compare, "zig_rows", return_value=CASE["expected"]), \
             patch.object(compare, "chromium_rows", return_value=CASE["expected"]):
            report = compare.collect([CASE], "zig", "chrome", 1)
        self.assertTrue(report["paired_complete"])
        self.assertEqual(report["paired_correct"], 1)
        self.assertEqual(len(report["cases"][0]["fixture_sha256"]), 64)
        self.assertIsNone(report["ratio"])


if __name__ == "__main__":
    unittest.main()
