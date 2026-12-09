import unittest

from test262_modes_v16 import status
from wide_css_batch_v16 import shard


class PhaseTests(unittest.TestCase):
    def test_runtime_negative_does_not_accept_parse_failure(self):
        echo = {"phase":"parse","error_name":"MissingBinding","assertions":0,"assertion_failed":False}
        self.assertEqual(status(echo,["runtime","ReferenceError"],True),"wrong_error_phase")
        echo["phase"]="runtime"
        self.assertEqual(status(echo,["runtime","ReferenceError"],True),"match")

    def test_unsupported_syntax_is_not_parse_pass(self):
        observed={"phase":"parse","error_name":"UnsupportedSyntax","assertions":0,"assertion_failed":False}
        self.assertEqual(status(observed,["parse","SyntaxError"],True),"engine_gap")

    def test_browser_syntax_without_phase_is_not_parse_pass(self):
        observed={"phase":"unknown_pre_execution","error":"SyntaxError","assertions":0,"assertion_failed":False}
        self.assertEqual(status(observed,["parse","SyntaxError"],False),"mismatch")

    def test_pass_requires_all_assertions(self):
        row={"phase":None,"error_name":None,"assertions":1,"assertion_failed":False}
        self.assertEqual(status(row,{"assertions":2},True),"mismatch")
        self.assertEqual(status(row,{"assertions":1},True),"match")

    def test_css_shard_number_is_stable(self):
        self.assertEqual(shard("/css/css-variables/variable-reference-09.html"),0)


if __name__=="__main__":
    unittest.main()
