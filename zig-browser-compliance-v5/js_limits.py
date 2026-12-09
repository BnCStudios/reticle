"""100 authored/bounded JS diagnostics fixtures; Node is a development oracle.

Gap means a documented subset exclusion on valid ECMAScript, not a pass.
Project-specific limits are not compared to Node. The exact fixture bytes and
CLI arguments are included in the case hash so independently run reports can
be tied to the same input without disclosing anything external.
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile


@dataclass(frozen=True)
class Case:
    feature: str
    source: str | bytes
    expected: str | dict
    reference: str | dict | None = None
    args: tuple[str, ...] = ()

    @property
    def data(self):
        return self.source.encode() if isinstance(self.source, str) else self.source


# Valid strict ECMAScript does not enter this table. Error kinds are matched
# against Node's portable ECMAScript error class, not V8's English wording.
NEGATIVE = [
    ("unfinished-block-comment", "/* no closing delimiter", "InvalidSyntax", "SyntaxError"),
    ("single-quote-unclosed", "'record", "InvalidString", "SyntaxError"),
    ("raw-line-break-in-double-quote", '"left\nright"', "InvalidString", "SyntaxError"),
    ("incomplete-hex-escape", r"'\x5'", "InvalidString", "SyntaxError"),
    ("invalid-unicode-hex-digit", r"'\u018G'", "InvalidString", "SyntaxError"),
    ("decimal-exponent-needs-digit", "1E+", "InvalidSyntax", "SyntaxError"),
    ("unclosed-parenthesis", "(1 + 2", "InvalidSyntax", "SyntaxError"),
    ("stray-closing-brace", "1; }", "InvalidSyntax", "SyntaxError"),
    ("binary-operator-without-rhs", "3 *", "InvalidSyntax", "SyntaxError"),
    ("missing-initializer-expression", "let x = ;", "InvalidSyntax", "SyntaxError"),
    ("missing-binding-name", "let = 1;", "InvalidSyntax", "SyntaxError"),
    ("keyword-in-binding-position", "let true = 1;", "InvalidSyntax", "SyntaxError"),
    ("const-without-initializer", "const count;", "InvalidSyntax", "SyntaxError"),
    ("conditional-without-colon", "true ? 6", "InvalidSyntax", "SyntaxError"),
    ("conditional-without-alternate", "false ? 6 : ", "InvalidSyntax", "SyntaxError"),
    ("empty-if-condition", "if () { 1; }", "InvalidSyntax", "SyntaxError"),
    ("unclosed-if-block", "if (true) { 1;", "InvalidSyntax", "SyntaxError"),
    ("else-without-if", "else { 1; }", "InvalidSyntax", "SyntaxError"),
    ("invalid-statement-after-else", "if (true) {} else )", "UnsupportedSyntax", "SyntaxError"),
    ("same-scope-let-redeclaration", "let response = 1; let response = 2;", "DuplicateBinding", "SyntaxError"),
    ("nested-scope-const-let-redeclaration", "{ const label = 'a'; let label = 'b'; }", "DuplicateBinding", "SyntaxError"),
    ("unbound-name-executed", "unknownLabel", "MissingBinding", "ReferenceError"),
    ("assignment-to-undeclared-strict-name", "unboundCounter = 1;", "MissingBinding", "ReferenceError"),
    ("lexical-self-initialization", "let selected = selected; selected", "MissingBinding", "ReferenceError"),
    ("nested-tdz-shadows-outer-name", "let count = 7; { count; let count = 9; }", "MissingBinding", "ReferenceError"),
    ("block-binding-not-visible-after-close", "{let onlyHere = 3;} onlyHere", "MissingBinding", "ReferenceError"),
    ("right-of-true-and-executes", "true && missingName", "MissingBinding", "ReferenceError"),
    ("alternate-conditional-executes", "false ? 1 : absent", "MissingBinding", "ReferenceError"),
    ("constant-reassignment", "const fixed=4; fixed=5;", "ImmutableBinding", "TypeError"),
    ("constant-write-through-inner-scope", "const limit=1; { limit=2; }", "ImmutableBinding", "TypeError"),
]

# Valid-ECMAScript checks. Most are documented subset exclusions; retain
# the leading-dot fixture in the same slot once both engines implement it.
# Gap cases must match named Zig diagnostics, not just generic exit.
VALID_REFERENCE = [
    ("loose-equality-coerces", "2 == '2'", {"kind": "boolean", "value": True}, {"kind": "boolean", "value": True}),
    ("loose-inequality-coerces", "2 != '2'", {"kind": "boolean", "value": False}, {"kind": "boolean", "value": False}),
    ("numeric-string-addition-coercion", "3 + '1'", {"kind": "string", "value": "31"}, {"kind": "string", "value": "31"}),
    ("numeric-boolean-subtraction-coercion", "5 - true", {"kind": "number", "value": 4}, {"kind": "number", "value": 4}),
    ("string-relational-ordering", "'a' < 'b'", {"kind": "boolean", "value": True}, {"kind": "boolean", "value": True}),
    ("boolean-unary-plus-coercion", "+true", {"kind": "number", "value": 1}, {"kind": "number", "value": 1}),
    ("null-unary-minus-coercion", "-null", {"kind": "number", "value": -0.0}, {"kind": "number", "value": -0.0}),
    ("hexadecimal-integer-spelling", "0x2a", {"kind": "number", "value": 42}, {"kind": "number", "value": 42}),
    ("binary-integer-spelling", "0b101", {"kind": "number", "value": 5}, {"kind": "number", "value": 5}),
    ("numeric-separator", "1_000", {"kind": "number", "value": 1000}, {"kind": "number", "value": 1000}),
    ("leading-dot-fraction", ".5", {"kind": "number", "value": 0.5}, {"kind": "number", "value": 0.5}),
    ("unicode-identifier", "let café = 4; café", "UnsupportedSyntax"),
    ("code-point-brace-escape", r"'\u{1F600}'", "InvalidString"),
    ("lone-utf16-high-surrogate", r"'\uD800'", "InvalidString"),
    ("lone-utf16-low-surrogate", r"'\uDC00'", "InvalidString"),
    ("identity-string-escape", r"'\q'", "UnsupportedSyntax"),
    ("newline-semicolon-insertion", "let a = 2\na + 1", "InvalidSyntax"),
    ("unbraced-if-statement", "let a=1; if (true) a=2; a", "UnsupportedSyntax"),
    ("function-scoped-var", "var x=3; x", {"kind": "number", "value": 3}, {"kind": "number", "value": 3}),
    ("array-literal", "[1, 2]", "UnsupportedSyntax"),
    ("object-literal", "({ x: 1 })", "InvalidSyntax"),
    ("named-function-call", "function f() { return 2; } f()", "UnsupportedSyntax"),
    ("arrow-function-value", "(() => 1)()", "InvalidSyntax"),
    ("bounded-for-loop", "let s=0; for (let i=0;i<2;i=i+1) {s=s+i;} s", "UnsupportedSyntax"),
    ("bounded-while-loop", "let i=0; while (i<2) {i=i+1;} i", "UnsupportedSyntax"),
    ("class-construction", "class A {} new A()", "UnsupportedSyntax"),
    ("typeof-operator", "typeof 2", {"kind": "string", "value": "number"}, {"kind": "string", "value": "number"}),
    ("bitwise-and", "6 & 3", {"kind": "number", "value": 2}, {"kind": "number", "value": 2}),
    ("power-operator", "2 ** 3", {"kind": "number", "value": 8}, {"kind": "number", "value": 8}),
    ("postfix-update", "let i=1; i++", {"kind": "number", "value": 1}, {"kind": "number", "value": 1}),
    ("compound-assignment", "let i=1; i+=2", "UnsupportedSyntax"),
    ("template-literal-interpolation", "`item ${1}`", "UnsupportedSyntax"),
    ("optional-property-read", "null?.name", "InvalidSyntax"),
    ("nullish-coalescing", "null ?? 7", "InvalidSyntax"),
    ("computed-string-property-read", "'xy'[0]", "UnsupportedSyntax"),
]


def valued(x):
    if isinstance(x, str):
        return {"kind": "string", "value": x}
    if isinstance(x, bool):
        return {"kind": "boolean", "value": x}
    if x is None:
        return {"kind": "undefined"}
    return {"kind": "number", "value": x}


def limited(label, data, expected, *args):
    return Case(label, data, expected if isinstance(expected, str) else valued(expected), None, args)


def text_value(label, data, expected, *args):
    return Case(label, data, valued(expected), None, args)


def names(n):
    return "".join(f"let x{i};" for i in range(n))


def declarations(n):
    return "{let a;}" * n


def contracts():
    return [
        limited("source-exact-8192-bytes", " " * 8191 + "7", 7),
        limited("source-plus-one-byte", " " * 8192 + "7", "SourceLimit"),
        limited("comment-still-counts-toward-source", "/*" + "x" * 8188 + "*/7", "SourceLimit"),
        limited("empty-source-completion", "", None),
        limited("token-exact-2048", ";" * 2048, None),
        limited("token-count-plus-one", ";" * 2049, "TokenLimit"),
        limited("fewer-wide-tokens-at-source-boundary", "1" + " " * 8190 + " ", 1),
        limited("parenthesized-expression-at-depth-boundary", "(" * 14 + "1" + ")" * 14, 1),
        limited("parenthesized-expression-past-depth-boundary", "(" * 15 + "1" + ")" * 15, "DepthLimit"),
        limited("unary-chain-at-depth-boundary", "+ " * 29 + "1", 1),
        limited("unary-chain-past-depth-boundary", "+ " * 30 + "1", "DepthLimit"),
        limited("lexical-live-binding-table-exact", names(63) + "let goal=7;goal", 7),
        limited("lexical-binding-table-plus-one", names(64) + "let over=3;over", "BindingLimit"),
        limited("block-lifetimes-reuse-binding-slots", "{let each=5;}" * 100 + "2", 2),
        limited("lexical-declaration-records-exact", declarations(256) + "5", 5),
        limited("lexical-declaration-records-plus-one", declarations(257) + "5", "BindingLimit"),
        limited("identifier-byte-limit-exact", f"let {'n'*48}=5;{'n'*48}", 5),
        limited("identifier-byte-limit-plus-one", f"let {'n'*49}=5;", "NameLimit"),
        limited("dotted-host-path-plus-one", f"host.{'m'*44}()", "NameLimit"),
        limited("zero-argument-host-not-installed", "state.reset()", "HostRejected"),
        limited("eight-argument-prefix-fits-parser", "state.test(1,2,3,4,5,6,7,8)", "HostRejected"),
        limited("nine-argument-host-limit", "state.test(1,2,3,4,5,6,7,8,9)", "ArgumentLimit"),
        text_value("ascii-string-byte-limit-exact", "'" + "a"*256 + "'", "a"*256),
        limited("ascii-string-byte-limit-plus-one", "'" + "a"*257 + "'", "StringLimit"),
        text_value("multibyte-string-byte-limit-exact", "'" + "é"*128 + "'", "é"*128),
        limited("multibyte-string-byte-limit-plus-one", "'" + "é"*128 + "a'", "StringLimit"),
        text_value("concat-output-at-byte-limit", "'" + "q"*192 + "'+'" + "r"*64 + "'", "q"*192 + "r"*64),
        limited("concat-output-past-byte-limit", "'" + "q"*192 + "'+'" + "r"*65 + "'", "StringLimit"),
        limited("malformed-utf8-rejected-before-parse", b"'\xff'", "InvalidString"),
        limited("zero-execution-fuel-with-empty-program", "", None, "--steps", "0"),
        limited("zero-execution-fuel-with-statement", "7", "WorkLimit", "--steps", "0"),
        limited("arithmetic-fuel-exact", "1+2", 3, "--steps", "4"),
        limited("arithmetic-fuel-one-short", "1+2", "WorkLimit", "--steps", "3"),
        limited("short-circuit-saves-fuel", "false && (9+8+7)", False, "--steps", "3"),
        limited("executed-rhs-consumes-fuel", "true && (9+8+7)", "WorkLimit", "--steps", "3"),
    ]


NODE = r"""
const fs = require('node:fs');
const vm = require('node:vm');
const fixtures = JSON.parse(fs.readFileSync(0, 'utf8'));
const output = fixtures.map(([id, src, compareValue]) => {
  try {
    const value = vm.runInNewContext('"use strict";\n'+src, Object.create(null),
      {timeout:400,contextCodeGeneration:{strings:false,wasm:false}});
    if (compareValue) {
      return [id, (typeof value === "number" && Number.isFinite(value)) || typeof value === "string" || typeof value === "boolean"
        ? {kind: typeof value, value}
        : {kind: typeof value}];
    }
    return [id, "accepted"];
  } catch(error) {
    return [id, error.name];
  }
});
process.stdout.write(JSON.stringify(output));
"""


def result(case, ident, actual, observations, error=None):
    ev = "js_reference" if case.reference else "zig_contract"
    data = dict(id=ident, track="js_limits", feature=case.feature,
                evidence=ev, status="not_run",
                case_sha256=hashlib.sha256(json.dumps(case.args).encode() + b"\0" + case.data).hexdigest())
    ref = observations.get(ident)
    if actual is None:
        return dict(data, detail=error)
    if isinstance(case.expected, str):
        wanted_diagnostic = "zig-js-core: " + case.expected
        native = (actual.returncode == 1 and actual.stdout == b""
                  and actual.stderr.decode(errors="replace").strip() == wanted_diagnostic)
        observed = (f"exit {actual.returncode}; stdout {len(actual.stdout)} bytes; "
                    + actual.stderr[:200].decode(errors="replace").strip())
    else:
        try:
            value = json.loads(actual.stdout)
        except (UnicodeError, ValueError):
            value = None
        matched = value == case.expected
        if matched and case.expected["kind"] == "number":
            matched = type(value["value"]) in (int, float)
        native = actual.returncode == 0 and not actual.stderr and matched
        observed = f"exit {actual.returncode}; decoded value matches expected: {matched}"
    if case.reference and ref is None and native:
        return dict(data, detail=f"{observed}; {error or 'independent observation missing'}")
    ref_match = case.reference is None or ref == case.reference
    status = ("gap" if case.reference == "accepted" else "pass") if native and ref_match else "fail"
    d = f"{observed}; Node observed {ref}, expected {case.reference}" if ref is not None else observed
    if not native:
        summary = case.expected if isinstance(case.expected, str) else case.expected["kind"]
        d = f"Native expected {summary}; {d}"
    return dict(data, status=status, detail=d)


def run_once(args):
    cases = [Case(*t) for t in NEGATIVE] + [Case(*t) if len(t) == 4 else Case(*t, "accepted") for t in VALID_REFERENCE] + contracts()
    assert len(cases) == 100, len(cases)
    indexed = {f"JS-L{i:03d}": case for i, case in enumerate(cases, 1)}
    assert len({(x.data, x.args) for x in cases}) == 100
    programs = [(ident, case.source, isinstance(case.reference, dict)) for ident, case in indexed.items() if case.reference]
    observations = {}
    ref_error = "Node unavailable"
    node = shutil.which(args.node)
    if node:
        try:
            proc = subprocess.run([node, "-e", NODE], input=json.dumps(programs).encode(),
                                  capture_output=True, timeout=15, check=True)
            observations = dict(json.loads(proc.stdout))
            if set(observations) != {key for key, *_ in programs}:
                raise ValueError("wrong oracle result IDs")
        except (subprocess.SubprocessError, OSError, TypeError, ValueError):
            observations = {}
            ref_error = "Node oracle could not produce all observations"
    results = []
    for ident, case in indexed.items():
        try:
            native = subprocess.run([str(args.zig.resolve()), "eval", *case.args], input=case.data,
                                    capture_output=True, timeout=4)
            results.append(result(case, ident, native, observations, ref_error))
        except subprocess.TimeoutExpired:
            row = result(case, ident, None, observations, "Native response exceeded four-second case deadline")
            results.append(dict(row, status="fail"))
        except OSError as error:
            results.append(result(case, ident, None, observations, f"Native unavailable: {error.__class__.__name__}"))
    return results


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--zig", type=Path, required=True, help="installed Zig JS CLI executable")
    cli.add_argument("--output", type=Path, required=True)
    cli.add_argument("--node", default="node", help="independent development oracle")
    args = cli.parse_args()
    results = run_once(args)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=args.output.parent, delete=False) as out:
        json.dump(results, out, indent=2, ensure_ascii=False)
        out.write("\n")
    Path(out.name).replace(args.output)
    counts = {s: sum(x["status"] == s for x in results) for s in ("pass", "fail", "gap", "not_run")}
    print("js_limits:", counts)
    return 1 if counts["fail"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
