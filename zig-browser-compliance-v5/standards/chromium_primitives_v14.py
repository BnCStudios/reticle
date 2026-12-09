"""Compare fixed primitive operator and script binding regressions with Chromium."""
import argparse
import hashlib
import json
from pathlib import Path
from chromium_test262 import chromium_identity, reference_tests, run_zig

PIN = "158.0.8127.107"
TESTS = (
    # Existing negative-support diagnostic inputs retained without edits.
    ("loose-equality-coerces", "2 == '2'", True),
    ("loose-inequality-coerces", "2 != '2'", False),
    ("numeric-string-addition-coercion", "3 + '1'", "31"),
    ("numeric-boolean-subtraction-coercion", "5 - true", 4),
    ("string-relational-ordering", "'a' < 'b'", True),
    ("boolean-unary-plus-coercion", "+true", 1),
    ("null-unary-minus-coercion", "-null", 0),
    ("function-scoped-var", "var x=3; x", 3),
    ("bitwise-and", "6 & 3", 2),
    ("power-operator", "2 ** 3", 8),
    ("postfix-update", "let i=1; i++", 1),
    # Higher-risk cases disambiguate correct semantics from result coincidence.
    ("verify-signed-zero", "Object.is(-null, -0)", True),
    ("strict-equality-does-not-coerce", "2 === '2'", False),
    ("nullish-equality-no-number-coercion", "undefined == null && !(null == 0)", True),
    ("supplementary-utf16-order", r"'\uD83D\uDE00' < '\uE000'", True),
    ("numeric-coercion-of-string-input", r"+'\uFEFF  0x2a\u2029'", 42),
    ("lone-missing-name-with-update", "typeof missing++", "ReferenceError"),
    ("unsigned-and-masked-shift", "(-1 >>> 0) - (1 << 33)", 4294967293),
    ("right-associative-power", "2 ** 3 ** 2", 512),
    ("parenthesized-power-base", "(-2) ** 2", 4),
    ("unary-power-base-is-syntax-error", "false && -2 ** 2", "SyntaxError"),
    ("negative-power-exponent", "2 ** -2", 0.25),
    ("var-hoisted-out-of-skipped-branch", "if(false) { var never = 5; } Object.is(never, undefined)", True),
    ("var-aliases-global-within-block", "var x=0; {var x=4;} x", 4),
    ("lexical-shadow-in-sibling-block", "{let x=99;} {var x=7;} x", 7),
    ("var-hoisting-lexical-conflict", "{let x; {var x;}}", "SyntaxError"),
    ("var-decl-without-initializer-keeps-value", "var x=3; var x; x", 3),
    ("numeric-prefix-and-postfix", "let x='2'; ++x === 3 && x-- === 3 && x === 2", True),
    ("const-update-error", "const x=1; x++;", "TypeError"),
)
ERRORS = {
    "SyntaxError": {"zig-js-core: InvalidSyntax", "zig-js-core: DuplicateBinding"},
    "ReferenceError": {"zig-js-core: MissingBinding"},
    "TypeError": {"zig-js-core: ImmutableBinding"},
}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("chromium", "zig", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    a = p.parse_args()
    exe, version, digest = chromium_identity(a.chromium, PIN)
    browser = reference_tests(exe, [dict(id=key, source=source, target=True) for key,source,_ in TESTS])
    rows = []
    for row, (key, source,want) in zip(browser,TESTS,strict=True):
        native = run_zig(str(a.zig.resolve(strict=True)), source)
        if isinstance(want, str) and want in ERRORS:
            passed = row["error"] == want and native.get("error") in ERRORS[want]
        elif key == "null-unary-minus-coercion":
            # JSON serializes browser -0 as 0. The adjacent Object.is case
            # captures its actual sign in both engines as a boolean.
            passed = row["error"] is None and row.get("value")=={"kind":"number","value":0} and native=={"kind":"number","special":"-0"}
        else:
            expected = {"kind":"boolean" if type(want) is bool else "string" if type(want) is str else "number", "value":want}
            passed = row["error"] is None and row.get("value") == expected and native == expected
        rows.append(dict(id=key, source=source, source_sha256=hashlib.sha256(source.encode()).hexdigest(),
                         chromium=row, zig=native, match=passed))
    matched = sum(r["match"] for r in rows)
    a.output.write_text(json.dumps({
        "scope":"Authored regression inputs; independent of broad upstream Test262 counts.",
        "chromium":{"version":version,"sha256":digest},
        "total":len(rows),"matched":matched,"cases":rows,
    }, indent=2)+"\n")
    print(f"{matched}/{len(rows)} matched pinned Chromium and the expected outcomes")
    return int(matched != len(rows))


if __name__ == "__main__":
    raise SystemExit(main())
