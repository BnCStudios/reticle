import unittest
from run_wpt_tree import expected_tree, manifest_cases, parse_cases

class WptTreeTests(unittest.TestCase):
    def test_preserves_data_line_endings_and_normalizes_metadata(self):
        src = ('#description\nscoped case\n#data\n<p>one\ntwo\n\n#errors\n'
               '#document\n| <html>\n|   <body>\n|     <p>\n|       "one\ntwo\n"\n')
        row,=parse_cases("fixture.dat",src)
        self.assertEqual(row["source"],"<p>one\ntwo\n")
        self.assertEqual(row["expected"][-1]["value"],"one\ntwo\n")

    def test_qualifies_namespaces_and_attributes(self):
        nodes=expected_tree(['| <html>','|   <svg svg>','|     xlink href="#x"','|     viewBox="0 0 1 1"'])
        self.assertEqual(nodes[1]["namespace"],"http://www.w3.org/2000/svg")
        self.assertEqual(nodes[1]["attributes"][1],
                         {"namespace":"http://www.w3.org/1999/xlink","local_name":"href","value":"#x"})

    def test_fragment_and_explicit_script_modes_are_not_counted(self):
        frag="#data\n<b>one\n#errors\n#document-fragment\np\n#document\n| <b>\n"
        mode="#data\n<b>one\n#errors\n#script-on\n#document\n| <b>\n"
        self.assertIn("skip",parse_cases("fixture.dat",frag)[0])
        self.assertIn("skip",parse_cases("fixture.dat",mode)[0])

    def test_manifest_identity_and_source_count(self):
        manifest,cases=manifest_cases()
        self.assertEqual(len(manifest["revision"]),40)
        self.assertEqual(len(cases),111)
        self.assertEqual(sum("expected" in r for r in cases),110)

if __name__=="__main__":
    unittest.main()
