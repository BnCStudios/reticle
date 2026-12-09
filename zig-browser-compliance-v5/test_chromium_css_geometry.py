from pathlib import Path
import unittest
from unittest.mock import patch

import chromium_css_geometry as g


class CssGeometryGate(unittest.TestCase):
    def test_registered_fixtures_have_complete_distinct_inputs(self):
        cases = g.cases()
        self.assertEqual([c.id for c in cases], [f"CSS-G{i:03}" for i in range(1,25)])
        self.assertEqual(len({(c.native_source(),c.mode) for c in cases}),24)
        self.assertEqual({c.mode for c in cases},{"compositor","block"})

    def test_browser_markup_retains_explicit_resets_and_escaped_script_data(self):
        inventory=g.cases()
        html=g.page_text(inventory)
        self.assertEqual(html.count("</script>"),1)
        self.assertIn(r"\u003cstyle>", html)
        self.assertIn("gap:6px",html)
        self.assertIn("width:fit-content",html)
        self.assertIn("getBoundingClientRect",html)

    def test_unavailable_browser_has_no_native_fallback(self):
        with patch.object(g,"native",side_effect=AssertionError("no native fallback")):
            result=g.compare(Path("/nonexistent/chromium"),Path("/nonexistent/zig"),"158.0.8127.107")
        self.assertEqual(result["counts"],{"pass":0,"fail":0,"not_run":24})
        self.assertIsNone(result["browser"])

    def test_visibility_projection_keeps_fractional_rectangles_without_rounding(self):
        h={"text":"A","display":"none","rect":{"x":8,"y":8,"width":0,"height":0}}
        v={"text":"B","display":"block","rect":{"x":8,"y":8,"width":91.5,"height":26.25},
           "color":[0,0,0],"background_color":None,"border_width":0,"border_color":[0,0,0]}
        boxes=g.projected({"boxes":[h,v]})
        self.assertEqual(len(boxes),1)
        self.assertEqual(boxes[0]["rect"],v["rect"])
        self.assertEqual(boxes[0]["color"],v["color"])
        self.assertIsNone(boxes[0]["border_color"])
        self.assertEqual(v["border_color"],[0,0,0])


if __name__=="__main__":
    unittest.main()
