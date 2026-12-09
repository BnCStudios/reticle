"""Compare lexical grammar, Annex B and update regression controls with Chromium."""
import argparse
import hashlib
import json
from pathlib import Path
from chromium_test262 import chromium_identity, reference_tests, run_zig

PIN = "158.0.8127.107"
TESTS = (
    ("newline-starts-prefix-not-postfix", "var x=1\nx\n++x; x", 2),
    ("newline-does-not-end-continuing-expression", "var x=1\nx\n+2", 3),
    ("line-terminators-terminate-line-comments", "var x=0; // ignored\u2028x=7; // ignore\u2029x", 7),
    ("line-terminator-in-comment-restricts-postfix", "var x=1; x /*\u2029*/ ++x; x", 2),
    ("chained-prefix-target-invalid", "var x=0; x\n++\n++\nx", "SyntaxError"),
    ("unicode-trivia-in-prefix", "var x=2; ++\u00a0((x)); x", 3),
    ("invalid-grouped-update", "var x=1; ++(x + 1);", "SyntaxError"),
    ("octal-and-nonoctal-decimal", "00077 === 63 && 09.5 === 9.5 && 08e1 === 80", True),
    ("sloppy-escape-width-and-value", r"'\377' === '\u00ff' && '\400' === ' 0' && '\08' === '\x008' && '\9' === '9'", True),
    ("strict-null-escape-is-legal", r"'use strict'; '\0' === '\x00'", True),
    ("strict-directive-in-prologue", "'other'\n'use strict'\n077", "SyntaxError"),
    ("escaped-directive-never-enables-strict", r"'use\x20strict'; 077", 63),
    ("strict-legacy-string-escape-is-illegal", r"'use strict'; '\9'", "SyntaxError"),
    ("leading-zero-separator-is-illegal", "00_7", "SyntaxError"),
    ("malformed-hex-escape-is-illegal", r"'\x0G'", "SyntaxError"),
    ("code-point-and-identity-escapes", r"'use strict'; '\u{1f600}' === '\ud83d\ude00' && '\q' === 'q'", True),
    ("out-of-range-escape-is-illegal", r"'\u{110000}'", "SyntaxError"),
    ("debugger-is-a-valid-statement", "debugger; 42", 42),
    ("reserved-word-is-not-a-binding", "var debugger = 1", "SyntaxError"),
    ("reserved-control-keyword-is-not-a-binding", "var finally = 1", "SyntaxError"),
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
