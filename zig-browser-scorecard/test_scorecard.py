import itertools
import unittest
from copy import deepcopy

from scorecard import ACTORS, ENGINES, EVIDENCE_CLASSES, METRICS, MIN_COMPARISON_ROUNDS, score


def fixture(kind="actual_browser", rounds=MIN_COMPARISON_ROUNDS, evidence_class=None):
    common = {"machine": "same-host", "protocol": "fresh-v1",
              "workload": "confirm-v1", "sampling": "paired-alternating"}
    expected = {"phase": "confirmed", "effects": 1}
    spec = {"schema": 1, "experiment_id": "check-001", "kind": kind, "rounds": rounds,
            "cases": [{"id": "confirm", "fixture_sha256": "a" * 64, "expected_outcome": expected}],
            "setups": {e: {"version": f"{e}-test-version", **common} for e in ENGINES}}
    if evidence_class is not None:
        spec["evidence_class"] = evidence_class
    rows = [{
        "experiment_id": spec["experiment_id"], "kind": kind,
        "engine": e, "engine_version": spec["setups"][e]["version"], "setup": common.copy(),
        "actor": a, "case": "confirm", "round": n, "fixture_sha256": "a" * 64,
        "outcome": expected.copy(), "latency_ms": n * (1 if e == "zig" else 2),
        **dict.fromkeys(METRICS, 0),
        **({} if evidence_class is None else {"evidence_class": evidence_class}),
    } for e, a, n in itertools.product(ENGINES, ACTORS, range(1, rounds + 1))]
    return spec, rows


class ScorecardTest(unittest.TestCase):
    def test_complete_actual_evidence_yields_scoped_ratios(self):
        card = score(*fixture())
        self.assertTrue(card["speed_comparison_eligible"])
        self.assertEqual(card["evidence_class"], "real_browser_evidence")
        self.assertEqual([x["actor"] for x in card["per_case_and_actor"]], ["human", "agent"])
        self.assertEqual(card["per_case_and_actor"][0]["zig"]["status"], "verified")
        self.assertEqual(card["per_case_and_actor"][0]["zig"]["latency_ms"],
                         {"median": 10.5, "p95_nearest_rank": 19})
        self.assertEqual(card["per_case_and_actor"][0]["chromium_over_zig_latency_ratio"],
                         {"median": 2.0, "p95_nearest_rank": 2.0})

    def test_missing_rows_are_not_failures_or_speed_evidence(self):
        s, rows = fixture()
        card = score(s, rows[:-20])
        self.assertEqual(card["comparison_blockers"], ["incomplete_paired_coverage"])
        chromium = card["per_case_and_actor"][1]["chromium"]
        self.assertEqual(chromium["status"], "untested")
        self.assertEqual((chromium["observed"], chromium["missing"]), (0, 20))
        self.assertIsNone(chromium["latency_ms"])
        self.assertNotIn("chromium_over_zig_latency_ratio", card["per_case_and_actor"][0])

    def test_synthetic_demo_never_earns_comparison(self):
        card = score(*fixture("synthetic_demo"))
        self.assertEqual(card["evidence_class"], "offline_fixture")
        self.assertEqual(card["comparison_blockers"], ["synthetic_demo_only"])
        self.assertNotIn("chromium_over_zig_latency_ratio", card["per_case_and_actor"][0])

    def test_non_real_browser_evidence_classes_never_earn_speed_comparison(self):
        self.assertEqual(EVIDENCE_CLASSES,
                         ("offline_fixture", "real_browser_evidence", "standards_compliance"))
        for cls in ("offline_fixture", "standards_compliance"):
            card = score(*fixture("actual_browser", evidence_class=cls))
            self.assertFalse(card["speed_comparison_eligible"])
            self.assertEqual(card["evidence_class"], cls)
            self.assertIn(f"evidence_class_{cls}_not_comparable", card["comparison_blockers"])
            self.assertNotIn("chromium_over_zig_latency_ratio", card["per_case_and_actor"][0])

    def test_cross_evidence_class_pooling_is_rejected(self):
        s, rows = fixture("actual_browser", evidence_class="real_browser_evidence")
        rows[0]["evidence_class"] = "offline_fixture"
        with self.assertRaisesRegex(ValueError, "evidence_class mismatch"):
            score(s, rows)

    def test_exact_outcome_types_and_forged_correctness(self):
        s, rows = fixture()
        rows[0]["outcome"]["effects"] = True
        rows[0]["correct"] = True
        card = score(s, rows)
        self.assertEqual(card["comparison_blockers"], ["incorrect_exact_outcomes"])
        self.assertEqual(card["per_case_and_actor"][0]["zig"]["correct"], 19)
        self.assertEqual(len(card["exact_outcome_mismatches"]), 1)

    def test_stale_rejection_is_not_retry_or_wrong_target(self):
        s, rows = fixture()
        rows[0].update(stale_rejections=2, retries=1, observation_count=3, observation_bytes=1500)
        card = score(s, rows)
        self.assertTrue(card["speed_comparison_eligible"])
        human = card["per_case_and_actor"][0]["zig"]
        self.assertEqual((human["stale_rejections"], human["retries"], human["wrong_target_actions"]),
                         (2, 1, 0))
        self.assertEqual((human["observation_count"], human["observation_bytes"]), (3, 1500))
        rows[0]["wrong_target_actions"] = 1
        self.assertIn("wrong_target_actions", score(s, rows)["comparison_blockers"])

    def test_mismatched_setups_with_valid_provenance(self):
        s, rows = fixture()
        s["setups"]["zig"]["machine"] = "different-host"
        for row in rows:
            if row["engine"] == "zig":
                row["setup"]["machine"] = "different-host"
        self.assertIn("setups_not_equivalent", score(s, rows)["comparison_blockers"])

    def test_reject_duplicate_wrong_hash_and_mislabeled_output(self):
        s, rows = fixture()
        with self.assertRaisesRegex(ValueError, "duplicate"):
            score(s, rows + [deepcopy(rows[-1])])
        bad = deepcopy(rows)
        bad[0]["fixture_sha256"] = "b" * 64
        with self.assertRaisesRegex(ValueError, "wrong fixture"):
            score(s, bad)
        bad = deepcopy(rows)
        bad[0]["kind"] = "synthetic_demo"
        with self.assertRaisesRegex(ValueError, "experiment/kind mismatch"):
            score(s, bad)

    def test_small_sample_blocks_speed_comparison(self):
        card = score(*fixture(rounds=3))
        self.assertEqual(card["comparison_blockers"], ["fewer_than_20_rounds"])

    def test_empty_roster_is_not_evidence(self):
        s, _ = fixture()
        card = score(s, [])
        self.assertEqual(card["comparison_blockers"], ["incomplete_paired_coverage"])
        self.assertEqual(card["per_case_and_actor"][0]["zig"]["status"], "untested")
        self.assertEqual(card["per_case_and_actor"][0]["zig"]["missing"], 20)


if __name__ == "__main__":
    unittest.main()
