import copy
import hashlib
import json
import unittest

from archive_trace import compile_trace

H = "a" * 64
R = "b" * 64
G = "c" * 40
LINK = "https://archive.invalid/"


def raw(x):
    return json.dumps(x, sort_keys=True).encode()


def hashed(x):
    return hashlib.sha256(x).hexdigest()


def sample(state="rendered_nonblank", diff=1):
    renderer = {"renderer_sha256": H}
    linked = {"chromium": {"executable_sha256": R, "scripts_enabled": False,
                           "network_mode": "offline", "png_sha256": H},
              "native": {"status": state, "exit": 0, "stdout_bytes": 64},
              "css_response_sha256": {LINK + "style.css": H}}
    replay = {**renderer, "schema": 1, "chromium_sha256": R,
              "original_document_manifest_sha256": H, "reference_viewport": [2, 3],
              "complete_linked_sites": 1, "nonblank_linked_frames": int(state == "rendered_nonblank"),
              "results": [{"url": LINK, "main_html_sha256": H, "stylesheet_occurrences": 1,
                           "exact_occurrences": 1, "linked_replay": linked}]}
    row = {"url": LINK, "exact_linked_replay": True, "native": state}
    if state == "rejected":
        linked["native"].update(exit=1, stdout_bytes=0,
                                stderr="CSS admission refused: UnsupportedProperty\nzig-styled-browser: UncertifiedStylesheet\n")
    if state == "rendered_nonblank":
        row["comparison"] = {"difference_pixels": diff, "pixel_count": 6, "nonflat_native": True}
    visual = {**renderer, "viewport": [2, 3], "native_nonblank_count": replay["nonblank_linked_frames"],
              "pinned_total": 1, "results": [row]}
    return replay, visual


def pack(replay, visual):
    enclosed = raw(replay)
    checked = raw({**visual, "input_receipt_sha256": hashed(enclosed)})
    receipt = {"evidence_sha256": {"ten.json": hashed(enclosed), "visual.json": hashed(checked)},
               "product": {"renderer_sha256": H, "original_total": visual["pinned_total"],
                           "original_first_frames": visual["native_nonblank_count"]}}
    return raw(receipt), enclosed, checked


class ArchiveTraceTests(unittest.TestCase):
    def record(self, state="rendered_nonblank", diff=1):
        return compile_trace(G, *pack(*sample(state, diff)))

    def rejection(self, replay, visual, error):
        with self.assertRaisesRegex(ValueError, error):
            compile_trace(G, *pack(replay, visual))

    def test_pixel_delta_is_not_parity(self):
        x = self.record()
        self.assertEqual(x["blockers"], {"first_frame_pixel_delta": 1})
        self.assertEqual((x["native_nonblank"], x["full_journeys_tested"]), (1, 0))

    def test_exact_static_frame_is_not_an_interactive_pass(self):
        x = self.record(diff=0)
        self.assertEqual(x["blockers"], {"static_frame_exact": 1})
        self.assertEqual(x["frontiers"][0]["interactive_journey"], "not_run_by_static_profile")

    def test_flat_not_a_page(self):
        self.assertEqual(self.record(state="flat_no_content")["blockers"], {"flat_snapshot": 1})

    def test_preserves_first_observed_error_separate_from_auxiliary(self):
        r, v = sample("rejected")
        v["results"][0].update(font_enriched=True, linked_reason="zig-styled-browser: FontRouteHeld")
        row = compile_trace(G, *pack(r, v))["frontiers"][0]
        self.assertEqual(row["engine_error"], "UncertifiedStylesheet")
        self.assertEqual(row["separate_font_supplement_error"], "FontRouteHeld")

    def test_missing_pins_are_not_engine_failure(self):
        r, v = sample("rejected")
        r["results"][0].update(exact_occurrences=0, linked_replay={"status": "not_run_incomplete_pins"})
        r["complete_linked_sites"] = 0
        v["results"][0]["exact_linked_replay"] = False
        x = compile_trace(G, *pack(r, v))
        self.assertEqual(x["blockers"], {"missing_stylesheet_pins": 1})
        self.assertEqual(x["exact_linked_replayed"], 0)

    def test_cannot_claim_comparison_with_wrong_chrome(self):
        r, v = sample()
        r["results"][0]["linked_replay"]["chromium"]["executable_sha256"] = H
        self.rejection(r, v, "Chromium reference")

    def test_scripts_on_is_different_profile(self):
        r, v = sample()
        r["results"][0]["linked_replay"]["chromium"]["scripts_enabled"] = True
        self.rejection(r, v, "Chromium reference")

    def test_rejected_cannot_leak_output(self):
        r, v = sample("rejected")
        r["results"][0]["linked_replay"]["native"]["stdout_bytes"] = 3
        self.rejection(r, v, "published")

    def test_hash_binding_and_commit_format(self):
        r, t, v = pack(*sample())
        with self.assertRaisesRegex(ValueError, "does not bind"):
            compile_trace(G, r, t + b" ", v)
        with self.assertRaisesRegex(ValueError, "full Git"):
            compile_trace("main", r, t, v)

    def test_double_count_and_missing_visual_pair(self):
        r, v = sample()
        r["results"].append(copy.deepcopy(r["results"][0]))
        self.rejection(r, v, "duplicate")

    def test_unbound_product_total(self):
        r, v = sample()
        v["native_nonblank_count"] = 2
        self.rejection(r, v, "counts")


if __name__ == "__main__":
    unittest.main()
