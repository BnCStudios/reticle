import unittest
from ratchet import compare, observations

def row(status, fingerprint="abc"):
    return dict(status=status, fingerprint=fingerprint)

class Tests(unittest.TestCase):
    def test_net_improvement_cannot_hide_regression(self):
        result = compare({"a": row("pass"), "b": row("fail"), "c": row("fail")},
                         {"a": row("fail"), "b": row("pass"), "c": row("pass")})
        self.assertEqual(result["status"], "mismatch")
        self.assertEqual(result["counts"], {"improved": 2, "regressed": 1})

    def test_known_failures_do_not_count_as_passes(self):
        baseline = {"a": row("pass"), "b": row("fail"), "c": row("excluded")}
        self.assertEqual(compare(baseline, baseline)["status"], "incomplete")
        self.assertEqual(compare(baseline, {**baseline, "b": row("pass")})["status"], "pass")

    def test_disappearing_fixture_and_changed_test_fail(self):
        result = compare({"a": row("pass"), "b": row("fail")},
                         {"b": row("pass", "new"), "c": row("pass")})
        self.assertEqual(result["counts"], {"fixture_changed": 1, "inventory_changed": 2})

    def test_skip_does_not_hide_known_failure(self):
        result = compare({"a": row("fail")}, {"a": row("excluded")})
        self.assertEqual(result["status"], "mismatch")

    def test_missing_execution_and_reference_drift_fail(self):
        result = compare({"a": row("fail"), "b": row("fail")},
                         {"a": row("not_run"), "b": row("reference_disagreement")})
        self.assertEqual(result["status"], "mismatch")

    def test_duplicate_rejected(self):
        fixture = dict(id="a", source="a", native={"candidate":{"status":"pass"}})
        with self.assertRaises(ValueError):
            observations("html_holdout", {"cases":[fixture,fixture]})

if __name__ == "__main__":
    unittest.main()
