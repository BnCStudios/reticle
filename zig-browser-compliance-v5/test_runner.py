import unittest
from run import LANES, summarize, unresolved, validate

class Gate(unittest.TestCase):
    def setUp(self):
        self.lane = LANES[0]
        self.rows = [{"id": key, "status":"pass", "evidence":"js_reference",
                      "feature":"Comparison semantic fixture"} for key in sorted(self.lane.ids())]

    def test_strict_plan(self):
        self.assertEqual(len(set.union(*(lane.ids() for lane in LANES))),500)
        self.assertEqual(len(validate(self.lane,self.rows)),100)

    def test_missing_duplicate_and_wrong_lane_fail(self):
        with self.assertRaises(ValueError): validate(self.lane,self.rows[:-1])
        with self.assertRaises(ValueError): validate(self.lane,self.rows[:-1]+self.rows[:1])
        with self.assertRaises(ValueError): validate(self.lane,[dict(x,id=x["id"].replace("JS-S","CSS-C")) for x in self.rows])

    def test_no_legal_browser_result_from_js_or_unresolved(self):
        with self.assertRaises(ValueError):
            validate(self.lane,[dict(x,evidence="browser_reference") for x in self.rows])
        result = sum((unresolved(lane,"No executable") for lane in LANES), [])
        self.assertEqual(summarize(result)["status"]["not_run"],500)
        self.assertEqual(summarize(result)["browser_reference"],0)

    def test_nonpass_explanation(self):
        for state in ("gap","fail","unsupported","not_run"):
            self.rows[0]["status"] = state
            with self.assertRaises(ValueError): validate(self.lane,self.rows)
            self.rows[0]["detail"] = "Reason"
            self.assertEqual(validate(self.lane,self.rows)[0]["status"],state)
            del self.rows[0]["detail"]

if __name__ == "__main__":
    unittest.main()
