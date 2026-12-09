import unittest

from wide_js import classify, expected_native, Unsupported


class ClassificationTests(unittest.TestCase):
    def classify(self, code, meta="description: Simple test"):
        return classify(("/*---\n"+meta+"\n---*/\n"+code).encode())

    def test_primitive_and_safe_conversion(self):
        _,assertions,outcome=self.classify('let n = Number("2"); assert.sameValue(n, 2);')
        self.assertEqual((assertions,outcome),(1,None))

    def test_unsupported_mode_and_dependency(self):
        for flags in ("flags: [onlyStrict]","flags: [module]","includes: [compareArray.js]"):
            with self.subTest(flags=flags), self.assertRaises(Unsupported):
                self.classify("assert.sameValue(1,1);","description: A\n"+flags)

    def test_no_top_level_calls_or_unrestricted_members(self):
        for code in ('window.fetch("https://example.invalid");','let x = 1; x.toString();',
                     "assert.sameValue(Math.constructor, 0);", "assert.sameValue(Number['constructor'], 0);",
                     "assert.sameValue(Number.constructor('return this')(), 0);",
                     'var Number = 0; assert.sameValue(Number("2"), 2);', 'eval("1");',
                     'assert.sameValue("hello" + missingBinding, "hello");'):
            with self.subTest(code=code), self.assertRaises(Unsupported):
                self.classify(code)

    def test_negative_is_explicit_and_primitive(self):
        _, calls, negative = self.classify("$DONOTEVALUATE(); 1__2;",
                              "description: A\nnegative:\n  phase: parse\n  type: SyntaxError")
        self.assertEqual((calls, negative), (0, ["parse","SyntaxError"]))
        self.assertEqual(expected_native({"error_name":"UnsupportedSyntax","assertion_failed":False},0,negative),
                         "engine_gap")

    def test_ignored_comments_and_markup_in_string(self):
        _, calls, _ = self.classify('/* unparsed: document.location */ assert.sameValue("</script>", "</script>");')
        self.assertEqual(calls,1)

if __name__=="__main__":
    unittest.main()
