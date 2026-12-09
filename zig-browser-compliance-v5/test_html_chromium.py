import json
import os
import subprocess
from pathlib import Path
import unittest
from unittest.mock import patch

import html_chromium as html

DOC = [{"kind": "element", "parent": None, "value": "html"},
       {"kind": "element", "parent": 0, "value": "head"},
       {"kind": "element", "parent": 0, "value": "body"}]

class HtmlTests(unittest.TestCase):
    def test_unique_authored_html_cases(self):
        rows = html.cases()
        self.assertEqual(len(rows), 30)
        self.assertEqual(len({r[0] for r in rows}), 30)
        self.assertEqual(len({r[2] for r in rows}), 30)
        self.assertIn("DOMParser", html.page_text())
        self.assertEqual(html.page_text().count("</script>"), 1)

    def test_projection_rejects_nonancestor_false_and_non_element_parents(self):
        self.assertEqual(html.validate_tree(DOC), DOC)
        for bad in (False, -1, 4):
            with self.assertRaises(ValueError):
                html.validate_tree(DOC + [{"kind":"text", "parent":bad, "value":"x"}])
        with self.assertRaises(ValueError):
            html.validate_tree(DOC+[{"kind":"text","parent":2,"value":"a"},{"kind":"text","parent":3,"value":"b"}])

    def test_missing_or_reordered_browser_data_never_validates(self):
        with self.assertRaises(ValueError):
            html.parse_reference("[]")
        rows = [{"id":key,"nodes":DOC} for key,_,_ in html.cases()]
        self.assertEqual(len(html.parse_reference(json.dumps(rows))),30)
        rows[0], rows[1] = rows[1],rows[0]
        with self.assertRaises(ValueError):
            html.parse_reference(json.dumps(rows))

    def test_unavailable_executable_is_not_run_not_gap(self):
        rows = html.compare(Path("/missing-local-chromium"),Path("/unused-native"))
        self.assertEqual(len(rows),30)
        self.assertTrue(all(r["status"]=="not_run" and "chromium" not in r for r in rows))

    def test_paired_rejection_is_mismatch_not_infrastructure(self):
        with patch.object(html,"reference",return_value={key:DOC for key,_,_ in html.cases()}), \
             patch.object(html,"native_snapshot",return_value={"parse_error":"UnclosedElement"}):
            self.assertTrue(all(r["status"]=="fail" for r in html.compare(Path("/mock"),Path("/mock"))))

    def test_native_cli_exercises_actual_parser_without_claiming_browser(self):
        native = Path(os.environ.get("ZIG_HTML",Path(__file__).resolve().parent.parent /
                                    "zig-browser-html-oracle-v6/zig-out/bin/zig-html-tree"))
        if not native.is_file():
            self.skipTest("native binary not built")
        projected = [html.native_snapshot(native, source) for _,_,source in html.cases()]
        self.assertEqual(len(projected),30)
        self.assertEqual(projected[0],DOC+[
            {"kind":"element","parent":2,"value":"p"},{"kind":"text","parent":3,"value":"sample"}])
        self.assertEqual(projected[7],DOC+[
            {"kind":"element","parent":2,"value":"p"},{"kind":"text","parent":3,"value":"one"}])
        self.assertEqual(projected[17],DOC+[
            {"kind":"element","parent":2,"value":"section"},{"kind":"element","parent":3,"value":"p"},
            {"kind":"text","parent":4,"value":"unfinished"}])
        strict = subprocess.run([str(native), "snapshot-strict"], input=html.cases()[17][2].encode(),
                                check=True, capture_output=True)
        self.assertEqual(json.loads(strict.stdout), {"schema":1,"parse_error":"UnclosedElement"})

if __name__ == "__main__":
    unittest.main()
