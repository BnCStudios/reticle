"""Adversarial regression and accounting tests for wpt_compat_ledger.py."""
from __future__ import annotations

import copy
import unittest

from wpt_compat_ledger import (
    DEFAULT_CENSUS,
    DEFAULT_LEDGER,
    DEFAULT_MARKDOWN,
    LedgerError,
    check_regression,
    load_json_with_sha256,
    render_markdown,
    validate_ledger,
)


class WptCompatLedgerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.census, cls.census_sha = load_json_with_sha256(DEFAULT_CENSUS)
        cls.ledger, _ = load_json_with_sha256(DEFAULT_LEDGER)

    def test_checked_in_ledger_and_markdown_are_valid_and_in_sync(self) -> None:
        summary = validate_ledger(self.ledger, self.census, self.census_sha)
        self.assertEqual(summary["wpt_revision"], "87fa1c988337be8a0629c8f78d7a89c8d29d8c32")
        self.assertEqual(summary["lane_count"], 12)
        self.assertEqual(summary["merged_zig_slices"], 5)
        self.assertEqual(summary["lanes"]["wpt_css_sealed_default"]["denominator"], 40514)
        self.assertEqual(summary["lanes"]["wpt_html"]["denominator"], 11453)
        self.assertEqual(summary["lanes"]["wpt_dom"]["denominator"], 871)
        self.assertEqual(summary["lanes"]["html_parser_dat"]["denominator"], 1973)
        self.assertEqual(summary["lanes"]["html_parser_dat"]["evidence_class"], "parser_subset")
        self.assertEqual(summary["lanes"]["wpt_html"]["evidence_class"], "real_browser_evidence")
        self.assertEqual(summary["lanes"]["zig_loopback_navigation_v2"]["passed"], 35)
        self.assertEqual(summary["lanes"]["zig_loopback_navigation_v2"]["evidence_class"], "offline_fixture")
        self.assertEqual(summary["lanes"]["zig_js_dom_events_parity_v4"]["passed"], 28)
        self.assertEqual(summary["lanes"]["zig_capability_worker_isolation_v3"]["passed"], 20)
        self.assertEqual(summary["lanes"]["zig_bigint_semantics_v4"]["passed"], 4)
        self.assertEqual(summary["lanes"]["zig_css_cascade_v4"]["passed"], 3)
        self.assertEqual(DEFAULT_MARKDOWN.read_text(encoding="utf-8"), render_markdown(self.ledger))

    def test_rejects_denominator_drift_against_pinned_census(self) -> None:
        bad = copy.deepcopy(self.ledger)
        for lane in bad["lanes"]:
            if lane["id"] == "wpt_css_sealed_default":
                lane["denominator"] -= 1
                lane["not_run"] -= 1
        with self.assertRaisesRegex(LedgerError, "denominator"):
            validate_ledger(bad, self.census, self.census_sha)

    def test_rejects_exercised_conservation_violation(self) -> None:
        bad = copy.deepcopy(self.ledger)
        bad["lanes"][0]["passed"] += 1
        with self.assertRaisesRegex(LedgerError, "exercised"):
            validate_ledger(bad, self.census, self.census_sha)

    def test_rejects_hidden_reference_browser_fallback(self) -> None:
        bad = copy.deepcopy(self.ledger)
        bad["lanes"][0]["fallback_to_reference_browser"] = True
        with self.assertRaisesRegex(LedgerError, "fallback_to_reference_browser"):
            validate_ledger(bad, self.census, self.census_sha)

    def test_rejects_pooling_and_evidence_class_conflation(self) -> None:
        pooled = copy.deepcopy(self.ledger)
        pooled["combined_score"] = 50.0
        with self.assertRaisesRegex(LedgerError, "Forbidden cross-suite pooling key"):
            validate_ledger(pooled, self.census, self.census_sha)

        conflated = copy.deepcopy(self.ledger)
        for lane in conflated["lanes"]:
            if lane["id"] == "html_parser_dat":
                lane["evidence_class"] = "real_browser_evidence"
        with self.assertRaisesRegex(LedgerError, "expected evidence_class"):
            validate_ledger(conflated, self.census, self.census_sha)

        claimed = copy.deepcopy(self.ledger)
        claimed["standards_compliance_claimed"] = True
        with self.assertRaisesRegex(LedgerError, "standards_compliance_claimed"):
            validate_ledger(claimed, self.census, self.census_sha)

    def test_rejects_omitted_dom_lane_or_undocumented_gap(self) -> None:
        no_dom = copy.deepcopy(self.ledger)
        no_dom["lanes"] = [l for l in no_dom["lanes"] if l["id"] != "wpt_dom"]
        no_dom["unsupported_features"] = [
            u for u in no_dom["unsupported_features"] if u["lane_id"] != "wpt_dom"
        ]
        with self.assertRaisesRegex(LedgerError, "Missing required lane: wpt_dom"):
            validate_ledger(no_dom, self.census, self.census_sha)

        undoc = copy.deepcopy(self.ledger)
        undoc["unsupported_features"] = [
            u for u in undoc["unsupported_features"] if u["lane_id"] != "wpt_dom"
        ]
        with self.assertRaisesRegex(LedgerError, "no entry in unsupported_features"):
            validate_ledger(undoc, self.census, self.census_sha)

    def test_rejects_inflated_wpt_credit_or_unguarded_merged_slice(self) -> None:
        inflated = copy.deepcopy(self.ledger)
        inflated["merged_zig_slices"]["slices"][0]["wpt_credit_claimed"] = True
        with self.assertRaisesRegex(LedgerError, "wpt_credit_claimed"):
            validate_ledger(inflated, self.census, self.census_sha)

        unguarded = copy.deepcopy(self.ledger)
        unguarded["non_poolable_overlaps"] = [
            ov for ov in unguarded["non_poolable_overlaps"]
            if ov["overlapping_lane"] != "zig_bigint_semantics_v4"
        ]
        with self.assertRaisesRegex(LedgerError, "non_poolable_overlaps must guard"):
            validate_ledger(unguarded, self.census, self.census_sha)

        bad_sha = copy.deepcopy(self.ledger)
        bad_sha["merged_zig_slices"]["slices"][0]["commits"][0] = "not-a-sha"
        with self.assertRaisesRegex(LedgerError, "40-char lowercase hex"):
            validate_ledger(bad_sha, self.census, self.census_sha)

        wrong_class = copy.deepcopy(self.ledger)
        for lane in wrong_class["lanes"]:
            if lane["id"] == "zig_css_cascade_v4":
                lane["evidence_class"] = "real_browser_evidence"
        with self.assertRaisesRegex(LedgerError, "offline_fixture"):
            validate_ledger(wrong_class, self.census, self.census_sha)

    def test_regression_gate_catches_pass_drop_mismatch_increase_and_slice_removal(self) -> None:
        self.assertEqual(check_regression(self.ledger, self.ledger), [])

        baseline_v1 = copy.deepcopy(self.ledger)
        baseline_v1.pop("merged_zig_slices")
        baseline_v1["lanes"] = baseline_v1["lanes"][:7]
        self.assertEqual(check_regression(baseline_v1, self.ledger), [])

        regressed = copy.deepcopy(self.ledger)
        for lane in regressed["lanes"]:
            if lane["id"] == "wpt_css_sealed_default":
                lane["passed"] -= 1
                lane["mismatches"] += 1
        errs = check_regression(self.ledger, regressed)
        self.assertTrue(any("passed regressed" in e for e in errs))
        self.assertTrue(any("mismatches increased" in e for e in errs))

        dropped_slice = copy.deepcopy(self.ledger)
        dropped_slice["merged_zig_slices"]["slices"].pop()
        slice_errs = check_regression(self.ledger, dropped_slice)
        self.assertTrue(any("Merged Zig slice removed" in e for e in slice_errs))


if __name__ == "__main__":
    unittest.main()
