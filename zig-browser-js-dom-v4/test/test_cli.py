import json
from pathlib import Path
import subprocess
import sys
import unittest
import xml.etree.ElementTree as ET

CLI = sys.argv.pop(1)
FIXTURE = Path(__file__).resolve().parent.parent / "fixtures" / "confirm.html"
PARITY_FIXTURE = Path(__file__).resolve().parent.parent / "fixtures" / "parity.html"
SVG = "{http://www.w3.org/2000/svg}"

def command(html, *args):
    return subprocess.run([CLI, *args], input=html, capture_output=True, timeout=5, check=False)

def state(html, *args):
    result = command(html, *args)
    if result.returncode:
        raise AssertionError(result.stderr.decode())
    payload = json.loads(result.stdout)
    return payload, ET.fromstring(payload["svg"])

class DomCli(unittest.TestCase):
    def test_real_source_and_css_activate_shared_view(self):
        seed = FIXTURE.read_bytes()
        baseline, svg = state(seed, "snapshot")
        self.assertEqual(baseline["generation"], 1)
        self.assertEqual([a["id"] for a in baseline["actions"]], ["confirm"])
        self.assertIn("Ready for check-in", [t.text for t in svg.findall(f"{SVG}text")])
        self.assertEqual((baseline["actions"][0]["rect"]["width"], baseline["actions"][0]["rect"]["height"]), (172, 50))
        rendered, svg = state(seed, "activate", "1", "confirm")
        self.assertEqual(rendered["generation"], 2)
        self.assertEqual([a["id"] for a in rendered["actions"]], ["finish"])
        text = list(svg.findall(f"{SVG}text"))
        self.assertEqual([(t.text, t.get("fill")) for t in text if t.text == "Confirmed"], [("Confirmed", "#254a7f")])
        self.assertNotIn("Confirm shift", [t.text for t in text])
        rect = rendered["actions"][0]["rect"]
        self.assertTrue(any(all(int(r.get(k)) == rect[k] for k in ("x", "y", "width", "height")) for r in svg.findall(f"{SVG}rect")))

    def test_inert_handlers_and_inactive_actions_do_not_execute(self):
        seed = b'<style>.off{display:none}</style><button id="off" class="off">Off</button><button id="locked" disabled>Locked</button><button id="ok">Okay</button><template><script data-on-click="ok">dom.setText("ok","Bad");</script></template><script data-on-click="off">dom.setText("off","Bad");</script><script data-on-click="locked">dom.setText("locked","Bad");</script>'
        out, _ = state(seed, "snapshot")
        self.assertEqual(out["actions"], [])
        for target, expected in (("off", b"InactiveControl"), ("locked", b"InactiveControl"), ("ok", b"NoHandler")):
            r = command(seed, "activate", "1", target)
            self.assertEqual((r.returncode, r.stdout), (1, b""))
            self.assertIn(expected, r.stderr)

    def test_source_strings_are_rendered_as_text_never_markup(self):
        seed = b'''<p id="status">Ready</p><button id="go">Go</button><script data-on-click="go">dom.setText('status', '<ok> & yes');</script>'''
        _, svg = state(seed, "activate", "1", "go")
        self.assertIn("<ok> & yes", [t.text for t in svg.findall(f"{SVG}text")])
        self.assertIsNone(svg.find("ok"))

    def test_reject_revision_bad_host_calls_and_external_scripts_without_partial_frame(self):
        fixtures = [
            (FIXTURE.read_bytes(), ["activate", "2", "confirm"], b"StaleGeneration"),
            (b'<button id="go">Go</button><script data-on-click="go">dom.setText("go","Never");dom.setText("missing","x");</script>', ["activate", "1", "go"], b""),
            (b'<button id="go">Go</button><script src="a.js" data-on-click="go"></script>', ["snapshot"], b"ExternalOrUnsupportedScript"),
        ]
        for src, argv, diagnostic in fixtures:
            r = command(src, *argv)
            self.assertEqual((r.returncode, r.stdout), (1, b""))
            self.assertIn(diagnostic, r.stderr)

    def test_two_real_actions_use_fresh_revisions_and_publish_one_final_frame(self):
        seed = FIXTURE.read_bytes()
        frame, svg = state(seed, "sequence", "1", "confirm", "2", "finish")
        self.assertEqual(frame["generation"], 3)
        self.assertIn("Complete", [t.text for t in svg.findall(f"{SVG}text")])
        stale = command(seed, "sequence", "1", "confirm", "1", "finish")
        self.assertEqual((stale.returncode, stale.stdout), (1, b""))
        self.assertIn(b"StaleGeneration", stale.stderr)

    def test_typed_event_cancellation_and_read_your_writes(self):
        seed = b'''<p id="status">A &amp; B</p><button id="go">Go</button>
            <script data-on-click="go">
            if (dom.getText('status') === 'A & B') {
                dom.setText('status', 'Staged');
                if (dom.getText('status') === 'Staged') {
                    dom.setText('status', 'Committed');
                    event.preventDefault();
                }
            }
            </script>'''
        frame, svg = state(seed, "activate", "1", "go")
        self.assertIs(frame["click_default_prevented"], True)
        self.assertIn("Committed", [t.text for t in svg.findall(f"{SVG}text")])

    def test_relayout_failure_discards_prepared_mutations(self):
        seed = b'''<p id="status">Ready</p><section id="bad" hidden><table></table></section><button id="go">Go</button>
            <script data-on-click="go">dom.setText('status','Never'); dom.setHidden('bad', false);</script>'''
        before, svg = state(seed, "snapshot")
        self.assertEqual(before["generation"], 1)
        self.assertIn("Ready", [t.text for t in svg.findall(f"{SVG}text")])
        r = command(seed, "activate", "1", "go")
        self.assertEqual((r.returncode, r.stdout), (1, b""))
        self.assertIn(b"UnsupportedElement", r.stderr)

    def test_disabled_property_changes_only_actionability_of_visible_control(self):
        seed = b'''<button id="go">Go</button><button id="finish" disabled>Finish</button>
            <script data-on-click="go">if (dom.isDisabled('finish')) {
                dom.setDisabled('finish', false);
                dom.setDisabled('go', true);
            }</script>
            <script data-on-click="finish">dom.setText('finish','Complete');</script>'''
        before, svg_before = state(seed, "snapshot")
        final, svg_after = state(seed, "activate", "1", "go")
        self.assertEqual([a["id"] for a in before["actions"]], ["go"])
        self.assertEqual([a["id"] for a in final["actions"]], ["finish"])
        boxes_before = [tuple(r.get(k) for k in ("x", "y", "width", "height")) for r in svg_before.findall(f"{SVG}rect")]
        boxes_after = [tuple(r.get(k) for k in ("x", "y", "width", "height")) for r in svg_after.findall(f"{SVG}rect")]
        self.assertEqual(boxes_before, boxes_after)

    def test_standard_inline_onclick_supplies_real_source_and_duplicate_binding_fails(self):
        seed = b'''<p id="status">Ready</p>
            <button id="go" onclick="dom.setText('status','Onclick ran')">Go</button>'''
        _, svg = state(seed, "activate", "1", "go")
        self.assertIn("Onclick ran", [t.text for t in svg.findall(f"{SVG}text")])
        ambiguous = seed + b'<script data-on-click="go">dom.setText("status","other");</script>'
        r = command(ambiguous, "snapshot")
        self.assertEqual((r.returncode, r.stdout), (1, b""))
        self.assertIn(b"DuplicateHandler", r.stderr)

    def test_identical_inputs_repeat_byte_for_byte(self):
        argv = ("activate", "1", "confirm")
        a = command(FIXTURE.read_bytes(), *argv)
        b = command(FIXTURE.read_bytes(), *argv)
        self.assertEqual(a.returncode, 0, a.stderr)
        self.assertEqual(a.stdout, b.stdout)

    def test_human_pointer_keyboard_and_agent_parity_on_controlled_fixture(self):
        seed = PARITY_FIXTURE.read_bytes()
        baseline, _ = state(seed, "snapshot")
        approve = next(a for a in baseline["actions"] if a["id"] == "approve")
        rect = approve["rect"]
        agent = command(seed, "activate", "1", "approve")
        pointer = command(seed, "pointer", "1", str(rect["x"] + 2), str(rect["y"] + 2))
        keyboard = command(seed, "keyboard", "1", "approve")
        self.assertEqual(agent.returncode, 0, agent.stderr)
        self.assertEqual(pointer.returncode, 0, pointer.stderr)
        self.assertEqual(keyboard.returncode, 0, keyboard.stderr)
        self.assertEqual(agent.stdout, pointer.stdout)
        self.assertEqual(agent.stdout, keyboard.stdout)
        payload = json.loads(agent.stdout)
        svg = ET.fromstring(payload["svg"])
        texts = [t.text for t in svg.findall(f"{SVG}text")]
        self.assertIn("Finalized (verified)", texts)
        miss = command(seed, "pointer", "1", "0", "0")
        self.assertEqual((miss.returncode, miss.stdout), (1, b""))
        self.assertIn(b"NoActionableTargetAtPoint", miss.stderr)

    def test_bounded_follow_up_budget_overflow_fails_closed(self):
        seed = b'''<p id="status">Ready</p><button id="loop">Loop</button>
            <script data-on-click="loop">dom.setText('status','Mutated'); event.enqueueClick('loop');</script>'''
        r = command(seed, "activate", "1", "loop")
        self.assertEqual((r.returncode, r.stdout), (1, b""))
        self.assertIn(b"DispatchBudgetExceeded", r.stderr)

if __name__ == "__main__":
    unittest.main(verbosity=2)
