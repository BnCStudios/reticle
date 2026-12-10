"""Authored controls, not official fixture scores."""
import json
import unittest

from helper_matrix import Refusal, project


class MatrixTests(unittest.TestCase):
    def parse(self, source):
        return project(source,json.loads)

    def test_closed_iteration_nested_matrix(self):
        rows=self.parse("""
        const data = [["0", "0px"], ["10%"]];
        function add(property) {
          for (const values of data) {
            if (values[1] === undefined)
              test_valid_value(property, values[0]);
            else
              test_valid_value(property, values[0], values[1]);
          }
        }
        add("inset-block");
        add("inset-inline");
        """)
        self.assertEqual(rows,[
            ("test_valid_value",("inset-block","0","0px")),
            ("test_valid_value",("inset-block","10%")),
            ("test_valid_value",("inset-inline","0","0px")),
            ("test_valid_value",("inset-inline","10%")),
        ])

    def test_template_destructure_and_asi(self):
        rows=self.parse("""
        const pairs = [["color","red"], ["width","17px"]];
        for (let [name, value] of pairs) {
          test_valid_value(`${name}`, value)
          test_invalid_value(name, "not-" + value);
        }
        """)
        self.assertEqual(rows,[
            ("test_valid_value",("color","red")),
            ("test_invalid_value",("color","not-red")),
            ("test_valid_value",("width","17px")),
            ("test_invalid_value",("width","not-17px")),
        ])

    def test_reject_dom_callbacks_evaluation_unbounded_or_ambiguous(self):
        for source in (
          'document.querySelector("div");', 'test_valid_value("color", getColor());',
          'eval("test_valid_value");', 'while (true) test_valid_value("color","red");',
          'for (const ch of "abc") test_valid_value("color",ch);',
          'function recur() {recur();} recur();',
          'const values=["red"]; target(values);',
          'const values=["red"]; for (const values of values) test_valid_value("color",values);',
          'test_valid_value("color","red") test_valid_value("color","green")',
          'const values=["red"]; test_valid_value("color",values[00]);',
          'test_valid_value(`${getName()}`, "inherit");',
          'test_valid_value("color","red"); const foo=010;',
        ):
            with self.subTest(source=source), self.assertRaises(Refusal):
                self.parse(source)

if __name__=="__main__":
    unittest.main()
