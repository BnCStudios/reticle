"""Run the native pure Zig subset through the public stdin command."""
import json
from pathlib import Path
import subprocess
import sys
import unittest

EXE = Path(sys.argv.pop(1)).resolve()

def invoke(source):
    return subprocess.run([EXE, "eval"], input=source, capture_output=True, timeout=3)

class CliTests(unittest.TestCase):
    def value(self, source, expected):
        actual = invoke(source.encode())
        self.assertEqual((actual.returncode, actual.stderr), (0, b""))
        self.assertEqual(json.loads(actual.stdout), expected)

    def reject(self, source, kind):
        actual = invoke(source if isinstance(source, bytes) else source.encode())
        self.assertEqual((actual.returncode, actual.stdout), (1, b""))
        self.assertEqual(actual.stderr.decode().strip(), f"zig-js-core: {kind}")

    def test_first_class_callable_has_no_exported_handle(self):
        self.value("const f=x=>x+1; f", {"kind":"function"})
        self.value("const f=x=>x+1; [2,4].map(f).reduce((a,b)=>a+b,0)", {"kind":"number","value":8})
        self.value(r"String.fromCharCode(0xD83D,0xDC1D)", {"kind":"string","value":"🐝"})
        self.reject(r"String.fromCharCode(0xD800)", "InvalidString")

    def test_long_text_support_is_not_limited_to_bigint_inputs(self):
        source = "'" + "l" * 800 + "'"
        self.value(source, {"kind": "string", "value": "l" * 800})

    def test_numeric_precedence_associativity_and_grouping(self):
        for expr, expected in [("2 + 3 * 5", 17), ("(2 + 3) * 5", 25),
                               ("12 - 5 - 2", 5), ("12 / 3 * 2", 8),
                               ("-5 % 3", -2), ("1.5e2 + +2", 152),
                               ("4. + 2", 6)]:
            with self.subTest(expr=expr):
                self.value(expr, {"kind": "number", "value": expected})

    def test_logic_returns_operands_does_not_evaluate_skipped_branches(self):
        self.value("false && missing(); '' || 'fallback'", {"kind": "string", "value": "fallback"})
        self.value("true || missing; 0 && unknown", {"kind": "number", "value": 0})
        self.reject("true && unknown", "MissingBinding")

    def test_strict_equality_comparisons_and_truth(self):
        self.value("1 !== '1' && null !== undefined && 3 <= 4 && !'' && 2 >= 1",
                   {"kind": "boolean", "value": True})
        self.value("'ok' === 'ok' && false === false && -0 === 0", {"kind": "boolean", "value": True})
        self.value("2 == 2", {"kind":"boolean", "value": True})
        self.value("3 + '1'", {"kind":"string", "value": "31"})

    def test_lexical_values_and_assignment_across_scoped_branch(self):
        self.value("let x; if (x) { x = 0; } else if (null) { x = 1; } else { let y = 6; x = y + 1; } x",
                   {"kind": "number", "value": 7})
        self.value("const x = 3; { let x = 4; x = 9; } x", {"kind": "number", "value": 3})
        self.reject("const x = 2; x = 3;", "ImmutableBinding")
        self.reject("{ let local = 3; } local", "MissingBinding")
        self.reject("const naked;", "InvalidSyntax")
        self.value("let a = 1; a++", {"kind":"number", "value":1})

    def test_conditional_expression_is_right_associative_and_lazy(self):
        self.value("let x = false ? unknown : true || false ? 2 + 3 : missing(); x",
                   {"kind": "number", "value": 5})
        self.value("(1 > 0 ? 'first' : 'last') + '!'", {"kind": "string", "value": "first!"})
        self.reject("true ? 2", "InvalidSyntax")

    def test_comments_and_utf8_with_escaped_strings(self):
        self.value('/* hello */ "Olá\\n" // previous literal\n + \'yes\\t\'',
                   {"kind": "string", "value": "Olá\nyes\t"})
        self.reject(b"'\xff'", "InvalidString")
        self.reject("'unterminated", "InvalidString")
        self.reject("/* unclosed", "InvalidSyntax")

    def test_hex_and_unicode_string_escapes(self):
        self.value(r"'\xE9' + '\u0020' + '\uD83D\uDC4B'", {"kind": "string", "value": "é 👋"})
        self.value(r"'\u00E9' === 'é'", {"kind": "boolean", "value": True})
        self.value(r"'a\0b'", {"kind": "string", "value": "a\x00b"})
        self.reject(r"'\uD800'", "InvalidString")
        self.reject(r"'\uDC4B'", "InvalidString")
        self.reject(r"'\xGG'", "InvalidSyntax")
        self.value(r"'\01'", {"kind": "string", "value": "\x01"})
        self.reject(r'"use strict"; "\01"', "InvalidSyntax")

    def test_special_numbers_and_tagged_nullish_returns(self):
        self.value("1 / 0", {"kind":"number", "special":"Infinity"})
        self.value("0 % 0", {"kind":"number", "special":"NaN"})
        self.value("(0 / 0) !== (0 / 0)", {"kind":"boolean", "value":True})
        self.value("null", {"kind":"null"})
        self.value("let x; x", {"kind":"undefined"})

    def test_limits_and_unsupported_syntax_fail_no_partial_output(self):
        for source, error in [
            (" " * 8193, "SourceLimit"),
            (";" * 2049, "TokenLimit"),
            ("(" * 36 + "1" + ")" * 36, "DepthLimit"),
            ("let " + "x" * 49, "NameLimit"),
            ("'"+ "a" * 1025 + "'", "StringLimit"),
            ("'" + "a" * 1018 + "' + '1234567'", "StringLimit"),
            ("".join(f"let x{n};" for n in range(65)), "BindingLimit"),
            ("f(1,2,3,4,5,6,7,8,9)", "ArgumentLimit"),
            ("while (true) { }", "WorkLimit"),
            ("for (;;) break outer;", "UnsupportedSyntax"),
            ("console.log('fixture')", "HostRejected"),
        ]:
            with self.subTest(error=error):
                self.reject(source, error)

    def test_native_bounded_loops(self):
        self.value("let n=0; do n++; while(n<3); while(n<5) n++;"
                   "for(let i=0;i<3;i++){if(i===1)continue; n+=i;} n;",
                   {"kind": "number", "value": 7})
        self.reject("continue;", "InvalidSyntax")

    def test_sparse_array_and_object_are_live_owned_records(self):
        self.value("let a=[1,,undefined]; let copy=a; a[6]=9; "
                   "a===copy && a.length===7 && !(1 in a) && (2 in a) && copy[6]===9;",
                   {"kind": "boolean", "value": True})
        self.value("let x={tag:'old', row:{n:2}}; let y=x; "
                   "y.row.n+=3; y.tag='new'; x.row.n===5 && x.tag==='new' && x===y;",
                   {"kind": "boolean", "value": True})

    def test_sparse_length_removes_index_but_not_ordinary_name(self):
        self.value("let a=[]; a[4294967294]=3; a['01']=7; a.length=2; "
                   "a.length===2 && a[4294967294]===undefined && a['01']===7;",
                   {"kind": "boolean", "value": True})

    def test_public_result_never_serializes_heap_identity(self):
        self.value("([1,2,3])", {"kind": "object"})
        self.value("({x:1,y:2})", {"kind": "object"})

    def test_execution_fuel_and_fresh_retry(self):
        a = subprocess.run([EXE, "eval", "--steps", "3"], input=b"1+2",
                           capture_output=True, timeout=3)
        self.assertEqual((a.returncode, a.stdout), (1, b""))
        self.assertIn(b"WorkLimit", a.stderr)
        b = subprocess.run([EXE, "eval", "--steps", "4"], input=b"1+2",
                           capture_output=True, timeout=3)
        self.assertEqual((b.returncode, b.stderr), (0, b""))
        self.assertEqual(json.loads(b.stdout), {"kind": "number", "value": 3})

if __name__ == "__main__":
    unittest.main()
