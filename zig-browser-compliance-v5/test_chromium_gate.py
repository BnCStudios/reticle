from pathlib import Path
import json
import unittest
from unittest.mock import patch

import chromium_gate as g

class StrictParity(unittest.TestCase):
    def test_missing_browser_marks_all_unrun(self):
        with patch.object(g, "run_zig", side_effect=AssertionError("no fallback")), patch.object(g,"native_visible",side_effect=AssertionError("no fallback")):
            report=g.summarize(*g.run(None,None,Path("zig-js"),Path("zig-css"),Path("zig-html")))
        self.assertEqual(report["status"],"blocked")
        self.assertGreater(report["counts"]["not_run"],200)
        self.assertEqual(report["counts"]["pass"],0)
        self.assertEqual(set(report["lanes"]),{"html","css","javascript"})

    def test_nonbrowser_cannot_claim_paired_pass(self):
        _,rows=g.run(None,None,Path("zig-js"),Path("zig-css"),Path("zig-html"))
        rows[0]["status"]="pass"
        with self.assertRaises(ValueError):
            g.summarize(None,rows)
        with self.assertRaises(ValueError):
            g.summarize({"version":"test double"},rows)

    def test_missing_or_duplicate_rows_never_pass(self):
        _,rows=g.run(None,None,Path("zig-js"),Path("zig-css"),Path("zig-html"))
        for r in (rows[:-1],rows[:-1]+rows[:1]):
            with self.assertRaises(ValueError):
                g.summarize(None,r)

    def test_script_only_embeds_fixed_input_as_escaped_strings(self):
        p=g.browser_js_page([("id","fixture","</script><script>not literal markup")])
        self.assertEqual(p.count("</script>"),1)
        self.assertIn(r"\u003c/script>",p)
        self.assertNotIn("node:",p)

    def test_tagged_negative_zero_and_malformed_value(self):
        inventory=[("id","semantic fixture","-0")]
        rows=[{"id":"id","ok":True,"value":{"kind":"number","special":"-0"}}]
        self.assertEqual(g.parse_js_rows(json.dumps(rows),inventory),rows)
        rows[0]["value"]={"kind":"number","value":True}
        with self.assertRaises(ValueError):
            g.parse_js_rows(json.dumps(rows),inventory)

if __name__=="__main__":
    unittest.main()
