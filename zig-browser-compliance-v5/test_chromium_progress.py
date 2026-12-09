from copy import deepcopy
import unittest
from chromium_progress import compare

def document():
    return {"target":"Chromium","browser":{"version":"1.2.3.4","launcher_sha256":"fixture-only"},
            "cases":[{"id":"a","lane":"html","feature":"tree","status":"fail","chromium":[1]},
                     {"id":"b","lane":"css","feature":"display","status":"pass","chromium":[2]}]}

class ProgressTests(unittest.TestCase):
    def test_counts_actual_before_after(self):
        a=document(); b=deepcopy(a); b["cases"][0]["status"]="pass"
        r=compare(a,b)
        self.assertEqual((r["old_matches"],r["new_matches"],r["fixed"],r["regressions"]),(1,2,1,0))

    def test_detects_regression(self):
        a=document(); b=deepcopy(a); b["cases"][1]["status"]="fail"
        self.assertEqual(compare(a,b)["regressions"],1)

    def test_cannot_credit_different_reference_or_unrun(self):
        a=document()
        for key,value in (("chromium",[99]),("status","not_run"),("feature","different fixture")):
            b=deepcopy(a); b["cases"][0][key]=value
            with self.assertRaises(ValueError):
                compare(a,b)
        b=deepcopy(a); b["browser"]["version"]="2.3.4.5"
        with self.assertRaises(ValueError):
            compare(a,b)

if __name__=="__main__":
    unittest.main()
