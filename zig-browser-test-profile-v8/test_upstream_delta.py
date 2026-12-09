import copy
import unittest

from upstream_delta import delta


def css(*statuses):
    return {"schema":1,"scope":"unchanged","revision":"sha","chromium":{"sha256":"x"},
            "shard":{"count":32,"index":0},"viewport":{"width":800},
            "counts":{**dict.fromkeys(["tracked_files","run_variants","reftest_variants","selected","eligible"],len(statuses)),
                      "exclusions":{}},
            "results":[{"url":f"/{n}","test":f"{n}.html","test_blob":f"t{n}",
                        "reference":f"{n}-ref.html","reference_blob":f"r{n}","operator":"==",
                        "chromium":{"status":"pass","test_rgb_sha256":"h"},"zig":{"status":state}}
                       for n,state in enumerate(statuses)]}


class Delta(unittest.TestCase):
    def test_improvement_does_not_cancel_regression(self):
        result=delta("css",css("pass","unsupported","unsupported"),css("mismatch","pass","pass"))
        self.assertEqual(result["counts"],{"recovered":2,"regressed":1})
        self.assertEqual(result["gate"],"fail")

    def test_fixture_change_cannot_credit_pass(self):
        a=css("unsupported")
        b=css("pass")
        b["results"][0]["reference_blob"]="changed"
        self.assertEqual(delta("css",a,b)["counts"],{"fixture_changed":1})

    def test_reference_change_blocks_credit(self):
        a=css("unsupported")
        b=css("pass")
        b["results"][0]["chromium"]["test_rgb_sha256"]="changed"
        self.assertEqual(delta("css",a,b)["counts"],{"reference_changed":1})

    def test_css_reference_mismatch_does_not_count_as_pass(self):
        a=css("unsupported")
        b=css("pass")
        for r in (a,b):
            r["results"][0]["chromium"]["status"]="mismatch"
        result=delta("css",a,b)
        self.assertEqual(result["counts"],{"status_shift":1})
        self.assertEqual(result["after_passes"],0)

    def test_dropped_or_unrun_case_fails(self):
        a=css("unsupported","pass")
        b=css("error")
        self.assertEqual(delta("css",a,b)["counts"],
                         {"membership_changed":1,"scope_changed":1,"unrun_or_error":1})

    def test_duplicate_id_is_rejected(self):
        a=css("pass")
        b=copy.deepcopy(a)
        b["results"].append(b["results"][0])
        with self.assertRaises(ValueError):
            delta("css",a,b)

if __name__=="__main__":
    unittest.main()
