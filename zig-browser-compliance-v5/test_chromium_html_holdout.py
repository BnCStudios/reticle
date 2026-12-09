from pathlib import Path
from unittest import mock
import json
import unittest

import chromium_html_holdout as holdout
import html_chromium


def row(kind, parent, value):
    return {"kind": kind, "parent": parent, "value": value}


class HoldoutIntegrity(unittest.TestCase):
    def test_fixture_inventory_is_disjoint_and_immutable_in_size(self):
        fixtures = holdout.cases()
        self.assertEqual(len(fixtures), 40)
        self.assertEqual(len({src for _, _, _, src in fixtures}), 40)
        self.assertTrue(set(key for key, *_ in fixtures).isdisjoint(key for key, *_ in html_chromium.cases()))
        self.assertTrue(set(src for _, _, _, src in fixtures).isdisjoint(src for _, _, src in html_chromium.cases()))
        self.assertEqual({group for _, group, _, _ in fixtures},
                         {"document", "recovery", "table/forms", "text/tokenizer", "special content"})

    def test_browser_fixture_keeps_script_markup_in_json_string(self):
        page = holdout.page_text()
        self.assertEqual(page.count("</script>"), 1)
        self.assertIn(r"\u003cscript", page)
        self.assertIn("default-src 'none'", page)

    def test_reference_requires_complete_order_and_valid_parent_topology(self):
        good = [{"id": key, "nodes": [row("element", None, "html")]} for key, *_ in holdout.cases()]
        self.assertEqual(len(holdout.parse_reference(json.dumps(good))), 40)
        with self.assertRaises(ValueError):
            holdout.parse_reference(json.dumps(good[:-1]))
        with self.assertRaises(ValueError):
            holdout.parse_reference(json.dumps(good[::-1]))
        good[0]["nodes"].append(row("text", 1, "wrong"))
        with self.assertRaises(ValueError):
            holdout.parse_reference(json.dumps(good))

    def test_first_difference_retains_exact_mismatch_and_native_rejection(self):
        root = row("element", None, "html")
        child = row("element", 0, "head")
        self.assertIsNone(holdout.first_difference([root, child], [root, child]))
        self.assertEqual(holdout.first_difference([root, child], [root]),
                         {"chromium_rows": 2, "zig_rows": 1})
        actual = row("element", 0, "body")
        self.assertEqual(holdout.first_difference([root, child], [root, actual]),
                         {"row": 1, "chromium": child, "zig": actual})
        self.assertEqual(holdout.first_difference([root], {"parse_error": "DepthLimit"}),
                         {"parse_error": "DepthLimit"})

    def test_browser_version_gate_rejects_wrong_or_unbranded_reference(self):
        for version in ("Chromium 159.0.0.0", "Node 158.0.8127.107", "Chromium 158.0.8127.107\nextra"):
            with mock.patch.object(holdout.subprocess, "run", return_value=mock.Mock(stdout=version)):
                with self.assertRaises(ValueError):
                    holdout.data_version(Path("test-double"))
        with mock.patch.object(holdout.subprocess, "run",
                               return_value=mock.Mock(stdout="Google Chrome for Testing 158.0.8127.107\n")):
            self.assertEqual(holdout.data_version(Path("test-double")),
                             "Google Chrome for Testing 158.0.8127.107")

    def test_strict_and_candidate_outcomes_remain_separately_identified(self):
        trees = {key: [row("element", None, "html")] for key, *_ in holdout.cases()}
        base, candidate = Path("baseline"), Path("candidate")
        src0 = holdout.cases()[0][3]
        src1 = holdout.cases()[1][3]

        def snapshot(exe, command, source):
            self.assertEqual(command, "snapshot")
            if (exe, source) in {(base, src0), (candidate, src1)}:
                return []
            return [row("element", None, "html")]

        with (mock.patch.object(holdout, "reference", return_value=trees),
              mock.patch.object(holdout, "data_version", return_value="synthetic test only"),
              mock.patch.object(holdout, "digest", return_value="synthetic test only"),
              mock.patch.object(holdout, "native_snapshot", side_effect=snapshot)):
            result = holdout.compare(Path("fixture-browser"), base, candidate)
        self.assertEqual(result["recovered"], ["HTML-H001"])
        self.assertEqual(result["regressed"], ["HTML-H002"])
        self.assertEqual(result["strict"], {"pass": 39, "fail": 1, "not_run": 0})
        self.assertEqual(result["candidate"], {"pass": 39, "fail": 1, "not_run": 0})


if __name__ == "__main__":
    unittest.main()
