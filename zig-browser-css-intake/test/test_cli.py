import json
import subprocess
import sys
import unittest

EXE = sys.argv.pop(1)


class StyledSnapshot(unittest.TestCase):
    def invoke(self, html):
        return subprocess.run([EXE, "snapshot"], input=html.encode(), capture_output=True, check=False)

    def test_stdin_to_visible_and_action_geometry(self):
        html = """<style>.hidden{display:none}.primary{color:#334455}</style>
        <main><button class="hidden">No</button><p> Fixture title </p>
        <button class="primary" style="color:#112233">Yes</button></main>"""
        run = self.invoke(html)
        self.assertEqual(run.returncode, 0, run.stderr)
        out = json.loads(run.stdout)
        self.assertEqual(out["schema"], "zig-css-intake/1")
        self.assertEqual([item["text"] for item in out["boxes"]], ["Fixture title", "Yes"])
        self.assertEqual(out["boxes"][1]["box"]["color"], {"r": 17, "g": 34, "b": 51, "a": 255})
        self.assertEqual([item["box"]["geometry"]["actionable"] for item in out["boxes"]], [False, True])
        self.assertEqual(out["boxes"][1]["box"]["geometry"]["id"], out["lines"][1]["node_id"])
        self.assertEqual(run.stdout, self.invoke(html).stdout)

    def test_rejected_sheet_produces_no_partial_stdout(self):
        run = self.invoke("<button>Yes</button><style>button{position:absolute}</style>")
        self.assertNotEqual(run.returncode, 0)
        self.assertEqual(run.stdout, b"")
        self.assertIn(b"UnsupportedPositionScope", run.stderr)


    def snapshot(self, html):
        run = self.invoke(html)
        self.assertEqual(run.returncode, 0, run.stderr)
        return json.loads(run.stdout)

    def test_descendants_children_and_attribute_selectors_use_real_dom(self):
        out = self.snapshot("""<style>
        .outer button, [data-hide='yes' i] { color:#aabbcc }
        .outer > button { color:#112233 }
        button[data-hide='yes' s] { display:none }
        </style><section class=outer><button>Direct</button>
        <div><button>Nested</button></div></section>
        <button DATA-HIDE=YES data-hide=yes>First attribute wins</button>
        <button data-hide=yes>Hidden</button>""")
        self.assertEqual([i["text"] for i in out["boxes"]], ["Direct", "Nested", "First attribute wins"])
        self.assertEqual([i["box"]["color"] for i in out["boxes"]],
                         [{"r": 17, "g": 34, "b": 51, "a": 255}, {"r": 170, "g": 187, "b": 204, "a": 255}, {"r": 170, "g": 187, "b": 204, "a": 255}])

    def test_attribute_references_decode_once_before_css_matching(self):
        out = self.snapshot("""<style>
        #go.ready[data-label='A&B']{color:#112233}
        [data-label='&lt;']{color:#334455}
        </style><button id=g&#x6f; class='ready&#32;more' data-label="A&amp;B">Match</button>
        <button data-label='&amp;lt;'>One decode</button>""")
        self.assertEqual([i["box"]["color"] for i in out["boxes"]],
                         [{"r": 17, "g": 34, "b": 51, "a": 255}, {"r": 51, "g": 68, "b": 85, "a": 255}])

    def test_pseudos_correspond_to_dom_state_and_first_legend_is_exempt(self):
        out = self.snapshot("""<style>
        :root > body {color:#010203}
        button:first-child:enabled {color:#112233}
        button:last-child:disabled {color:#8899aa}
        section > button:first-child {display:none}
        </style><html><body><fieldset disabled><legend>Ready <button>Inside legend</button></legend>
        <button>Fieldset-disabled</button></fieldset>
        <section>text is not an element<button>Hidden first child</button><button>Second child</button></section>
        </body></html>""")
        buttons = [i for i in out["boxes"] if i["box"]["control"]]
        self.assertEqual([i["text"] for i in buttons], ["Inside legend", "Fieldset-disabled", "Second child"])
        self.assertEqual([i["box"]["geometry"]["actionable"] for i in buttons], [True, False, True])
        self.assertEqual([i["box"]["color"] for i in buttons],
                         [{"r": 17, "g": 34, "b": 51, "a": 255}, {"r": 136, "g": 153, "b": 170, "a": 255}, {"r": 1, "g": 2, "b": 3, "a": 255}])

    def test_important_priority_works_against_normal_inline_and_inline_important_wins(self):
        out = self.snapshot("""<style>button{color:#112233!important} .a{color:#8899aa}</style>
        <button class=a style='color:#334455'>Author wins</button>
        <button class=a style='color:#445566 !important'>Inline wins</button>""")
        self.assertEqual([i["box"]["color"] for i in out["boxes"]],
                         [{"r": 17, "g": 34, "b": 51, "a": 255}, {"r": 68, "g": 85, "b": 102, "a": 255}])

    def test_media_attributes_and_nested_groups_use_viewport_and_preserve_order(self):
        out = self.snapshot("""<style media=print>button{display:none}</style>
        <style media='screen and (orientation:landscape)'>
          button { color:#010203 }
          @media (width:640px) {
            button { color:#112233 }
            @media (max-height:480px) { button[data-id='A,{x}'] {color:#223344} }
          }
          @media (min-width:641px) { button {display:none} }
        </style><button data-id='A,{x}'>Conditional</button><button>Fallback</button>""")
        self.assertEqual([i["box"]["color"] for i in out["boxes"]],
                         [{"r": 34, "g": 51, "b": 68, "a": 255}, {"r": 17, "g": 34, "b": 51, "a": 255}])

    def test_box_geometry_includes_padding_margin_border_and_colors(self):
        out = self.snapshot("""<style>button{ box-sizing:border-box;width:100px;height:32px;
        margin:3px 0 0 5px;padding:2px 0 0 7px;background-color:#102030;
        border-color:#405060;border-width:2px}</style><button>Join</button><p>Plain</p>""")
        button = out["boxes"][0]["box"]
        self.assertEqual(button["geometry"]["rect"], {"x": 13, "y": 11, "width": 100, "height": 32})
        self.assertEqual(out["lines"][0]["rect"], {"x": 22, "y": 15, "width": 32, "height": 16})
        self.assertEqual(button["border_width"], 2)
        self.assertEqual(button["border_color"], {"r": 64, "g": 80, "b": 96, "a": 255})
        self.assertEqual(button["background_color"], {"r": 16, "g": 32, "b": 48, "a": 255})
        self.assertIsNone(out["boxes"][1]["box"]["background_color"])

    def test_opaque_rgba_and_unsupported_translucency_at_cli_boundary(self):
        html = """<style>button{color:rgba(17,34,51,1)}</style><button>Opaque</button>"""
        color = self.snapshot(html)["boxes"][0]["box"]["color"]
        self.assertEqual(color, {"r": 17, "g": 34, "b": 51, "a": 255})

        translucent = self.invoke(html.replace("51,1)", "51,.5)"))
        self.assertNotEqual(translucent.returncode, 0)
        self.assertEqual(translucent.stdout, b"")
        self.assertIn(b"UnsupportedAlphaColor", translucent.stderr)

    def test_white_space_pre_and_explicit_breaks_reach_native_lines(self):
        out = self.snapshot("""<section style='white-space:pre-wrap'><p> A  B<br>C
 D</p></section>
        <p> ordinary   words <br>     tail </p>""")
        self.assertEqual([i["text"] for i in out["boxes"]], [" A  B\nC\n D", "ordinary words\ntail"])
        self.assertEqual([i["box"]["geometry"]["line_count"] for i in out["boxes"]], [3, 2])

    def test_nowrap_rejects_overwide_and_rule_failure_leaves_stdout_empty(self):
        for html, typed_error in [
            ("<p style='width:10px;white-space:nowrap'>Overwide</p>", b"InvalidMetrics"),
            ("<style>@media (width:40ch){p{display:none}}</style><p>Empty</p>", b"UnsupportedMedia"),
            ("<style>@font-face{font-family:x}</style><p>Empty</p>", b"UnsupportedAtRule"),
        ]:
            with self.subTest(html=html):
                run = self.invoke(html)
                self.assertEqual(run.returncode, 1)
                self.assertEqual(run.stdout, b"")
                self.assertIn(typed_error, run.stderr)


if __name__ == "__main__":
    unittest.main()
