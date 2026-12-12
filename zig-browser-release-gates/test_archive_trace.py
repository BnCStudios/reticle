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
                           "network_mode": "offline", "png_sha256": H, "requests": ["/", "/style.css"]},
              "native": {"status": state, "exit": 0, "stdout_bytes": 64, "requests": ["/", "/style.css"]},
              "css_response_sha256": {LINK + "style.css": H}}
    replay = {**renderer, "schema": 1, "chromium_sha256": R,
              "original_document_manifest_sha256": H, "reference_viewport": [2, 3],
              "complete_linked_sites": 1, "nonblank_linked_frames": int(state == "rendered_nonblank"),
              "results": [{"url": LINK, "main_html_sha256": H, "stylesheet_occurrences": 1,
                           "exact_occurrences": 1, "linked_replay": linked}]}
    row = {"url": LINK, "exact_linked_replay": True, "native": state}
    if state != "rejected":
        linked["native"].update(png_sha256=H, rgb_sha256=R, actions=1)
    if state == "rejected":
        linked["native"].update(exit=1, stdout_bytes=0,
                                stderr="CSS admission refused: UnsupportedProperty\nzig-styled-browser: UncertifiedStylesheet\n")
    if state == "rendered_nonblank":
        linked["rgb_difference_pixels"] = diff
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

    def font_fixture(self):
        r, v = sample("rejected")
        v["results"][0].update(font_enriched=True, linked_reason="zig-styled-browser: FontRouteHeld")
        r["results"][0]["linked_replay"]["native"]["requests"] = ["/", "/style.css"]
        f = {"schema": 1, "url": LINK, "renderer_sha256": H,
             "scope": "Exact archived HTML, CSS, and pinned downloadable fonts; no site script execution; other network requests unserved.",
             "resources": {LINK: H, LINK + "style.css": H},
             "pinned_font_assets": [{"url": LINK + "face.woff2", "original_sha256": H, "decoded_sha256": R}],
             "local_reference_evidence_sha256": H,
             "chromium": {"sha256": R, "png_sha256": H},
             "native": {"status": "rejected", "exit": 1, "stdout_bytes": 0,
                        "requests": ["/", "/style.css"], "stderr": "zig-styled-browser: FontRouteHeld"}}
        return r, v, f

    def font_receipts(self, replay, visual, font):
        supplement = raw(font)
        visual["font_receipt_sha256"] = hashed(supplement)
        release, replay, visual = pack(replay, visual)
        release = json.loads(release)
        release["evidence_sha256"]["font-site.json"] = hashed(supplement)
        return raw(release), replay, visual, supplement

    def test_font_profile_is_verified_but_earlier_primary_blocker_and_count_remain(self):
        trace = compile_trace(G, *self.font_receipts(*self.font_fixture()))
        row = trace["frontiers"][0]
        self.assertEqual(row["engine_error"], "UncertifiedStylesheet")
        self.assertEqual(row["font_supplement"]["engine_error"], "FontRouteHeld")
        self.assertFalse(row["font_supplement"]["compared_pixels"])
        self.assertEqual(trace["native_nonblank"], 0)

    def test_font_profile_detects_unbound_bytes(self):
        release, replay, visual, font = self.font_receipts(*self.font_fixture())
        with self.assertRaisesRegex(ValueError, "not bound"):
            compile_trace(G, release, replay, visual, font + b" ")

    def test_font_profile_refuses_changed_source_and_reference(self):
        for field, value, error in (("resources", {LINK: R}, "provenance differs"),
                                    ("chromium", {"sha256": H, "png_sha256": R}, "Chromium supplement")):
            r, v, f = self.font_fixture()
            f[field] = value
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, error):
                compile_trace(G, *self.font_receipts(r, v, f))

    def test_font_profile_refuses_unsealed_duplicate_or_non_atomic_output(self):
        for variant, error in (("duplicate", "duplicate supplement"),
                               ("hash", "font is not sealed"),
                               ("stdout", "atomic refusal"),
                               ("routes", "request sequence"),
                               ("error", "disagrees")):
            r, v, f = self.font_fixture()
            if variant == "duplicate":
                f["pinned_font_assets"].append(dict(f["pinned_font_assets"][0]))
            elif variant == "hash":
                f["pinned_font_assets"][0]["decoded_sha256"] = "bad"
            elif variant == "stdout":
                f["native"]["stdout_bytes"] = 1
            elif variant == "routes":
                f["native"]["requests"].append("/other.css")
            else:
                f["native"]["stderr"] = "zig-styled-browser: Different"
            with self.subTest(variant=variant), self.assertRaisesRegex(ValueError, error):
                compile_trace(G, *self.font_receipts(r, v, f))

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

    def test_same_pixels_cannot_hide_missing_linked_request(self):
        r, v = sample(diff=0)
        r["results"][0]["linked_replay"]["native"]["requests"] = ["/"]
        trace = compile_trace(G, *pack(r, v))
        self.assertEqual(trace["blockers"], {"linked_request_delta": 1})
        row = trace["frontiers"][0]
        self.assertEqual(row["first_linked_request_delta"], {"index": 1, "native": None, "chromium": "/style.css"})
        self.assertTrue(row["compared_pixels"])
        self.assertEqual(trace["native_nonblank"], 1)

    def test_malformed_linked_request_trace_refused(self):
        r, v = sample()
        r["results"][0]["linked_replay"]["native"]["requests"] = ["https://example.invalid/"]
        self.rejection(r, v, "invalid linked request trace")

    def test_comparison_must_match_linked_replay(self):
        r, v = sample()
        v["results"][0]["comparison"]["difference_pixels"] = 0
        self.rejection(r, v, "pixel difference disagrees")

    def test_rendered_and_flat_snapshots_require_hashes(self):
        for state in ("rendered_nonblank", "flat_no_content"):
            r, v = sample(state)
            del r["results"][0]["linked_replay"]["native"]["rgb_sha256"]
            self.rejection(r, v, "unsealed native snapshot")

    def test_required_css_provenance_cannot_be_empty(self):
        r, v = sample()
        r["results"][0]["linked_replay"]["css_response_sha256"] = {}
        self.rejection(r, v, "missing CSS byte provenance")

    def test_normalized_admission_error_stays_separate_from_cli_error(self):
        r, v = sample("rejected")
        r["results"][0]["linked_replay"]["native"]["stderr"] = (
            "CSS admission refused: normalized rule 4, byte 328: UnsupportedProperty\n"
            "zig-styled-browser: UncertifiedStylesheet\n")
        row = compile_trace(G, *pack(r, v))["frontiers"][0]
        self.assertEqual(row["engine_error"], "UncertifiedStylesheet")
        self.assertEqual(row["native_diagnostic"], {"stage": "css_admission", "reason": "UnsupportedProperty",
                                                    "normalized_rule": 4, "byte_offset": 328})

    def test_ambiguous_native_diagnostic_refused(self):
        r, v = sample("rejected")
        r["results"][0]["linked_replay"]["native"]["stderr"] += "zig-styled-browser: OtherError\n"
        self.rejection(r, v, "ambiguous native error")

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
