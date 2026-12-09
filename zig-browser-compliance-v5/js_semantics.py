"""Run 100 fixed ECMAScript subset programs through native Zig and Node."""
from __future__ import annotations

import argparse
from collections import Counter
import json
import math
import os
from pathlib import Path
import shutil
import subprocess

# This inventory is source-controlled: never accept code from CLI arguments, an
# external page, a dependency repository, or a user's selected file.
FAMILIES = {
    "arithmetic and precedence": [
        "2 + 3 * 5", "(2 + 3) * 5", "20 / 5 / 2", "20 / (5 / 2)",
        "14 - 3 - 2", "13 - (3 - 2)", "17 % 5 * 2",
        "1 + 8 / 4 - 0.5", "-2 * -3 + +4", "8 - -3 * (2 + 1)",
    ],
    "numeric representation": [
        "1.25e+2 + 1.25e-2", "7. + .25", "9007199254740992 + 1",
        "9007199254740991 + 1", "2.2250738585072014e-308 / 2",
        "5e-324 / 2", "1.7976931348623157e308 * 2", "1.25e-500",
        "0.1 + 0.2", "4503599627370496 + 0.5",
    ],
    "signed zero and non-finite arithmetic": [
        "-0", "0 / -2", "-4 % 2", "1 / -0", "0 / 0",
        "(1 / 0) - (1 / 0)", "(1 / 0) % 2", "3 % (1 / 0)",
        "0 * (1 / 0)", "(-0) * -2",
    ],
    "strict comparison and identity": [
        "0 === -0", "(0 / 0) === (0 / 0)", "(0 / 0) !== (0 / 0)",
        "null !== undefined", "true !== 1", "'7' !== 7",
        "(1 / 0) > 1.7976931348623157e308", "(0 / 0) >= 0",
        "-2 <= -1 && -2 < -1", "9007199254740992 === 9007199254740993",
    ],
    "string decoding and equality": [
        r"'\u00e9' === 'é'", r"'\x61' + '\u0062'", r"'\uD83D\uDE80' === '🚀'",
        r"'\n\t\r'", r"'zero\0end'", r"""'it\'s' === "it's" """.strip(),
        r"'\u0065\u0301' !== 'é'", r"'a\\b' + ':'", "'' === ''",
        "'line continued\\\nthrough source'",
    ],
    "truthiness and short circuit": [
        "0 && missing", "'left' || missing", "null || 3",
        "undefined && missing", "(0 / 0) || 'NaN fallback'",
        "false || true && 7", "(false || true) && ''",
        "'' && missing", "!(-0) && !!(1 / 0)", "!false && !null && !undefined",
    ],
    "lazy conditional expressions": [
        "true ? 3 : missing", "false ? missing : 4", "0 ? 'a' : 'b'",
        "'' ? (1 / 0) : (7 % 4)", "true ? false ? 1 : 2 : 3",
        "false ? 1 : true ? 2 : 3", "(false ? 1 : 2) + 3",
        "false || false ? 1 : 2", "null ? 1 : undefined",
        "0 ? 1 : 'right' && 9",
    ],
    "lexical bindings and block scope": [
        "let x; x", "let x = 2; x = x + 3; x",
        "const x = 7; { let x = 11; x = 13; } x",
        "let x = 1; { const y = 2; x = x + y; } x",
        "let a = 2; let b = a * 3; a = b + a; a",
        "let x = 'a'; { let x = 'b'; { let x = 'c'; x = x + 'd'; } } x",
        "let x = 3; { x = 8; let y = x; } x",
        "let a = 10; { let a = 20; let b = a; } { let b = a * 2; a = b; } a",
        "let a = true; a = null; a", "let a = 10; { { a = a * 2; } } a",
    ],
    "branch control and state": [
        "let x = 1; if (true) { x = 2; } else { x = 3; } x",
        "let x = 1; if (false) { x = 2; } else { x = 3; } x",
        "let x = 0; if (false) { x = 1; } else if (2 > 1) { x = 2; } else { x = 3; } x",
        "let x = 7; if (0) { x = 11; } x",
        "let x = 0; if ('y') { if (false) { x = 1; } else { x = 2; } } x",
        "let x = 4; if (true) { let x = 5; x = 6; } x",
        "let x = 1; if (false) { missing; } else { x = 3; } x",
        "let x = 1; if ('' || 9) { x = x * 2; } if (x > 1) { x = x * 2; } x",
        "let x; if (!x) { x = 'assigned'; } x",
        "let x = 3; if (-0) { x = 5; } else if (0 / 0) { x = 7; } else { x = 11; } x",
    ],
    "token boundaries and statements": [
        "/* a */ 7 + /* b */ 2",
        "7 // comment\n + 4", "let _n = 6; let $n = 2; _n * $n",
        "let iffy = 7; let trueish = 11; iffy + trueish",
        ";; 2 + 3", "let x = 4; { x = 5 } x",
        "let a = 11;\r\na * 2", "/**/ let _ = 2; /**/ _ /* end */",
        "let n2 = 1; n2 = n2+2; n2", "// no statements\n",
    ],
}

NODE_ORACLE = r"""
const fs = require('node:fs');
const vm = require('node:vm');
const cases = JSON.parse(fs.readFileSync(0, 'utf8'));
const encode = value => {
  if (value === null) return {kind: 'null'};
  const kind = typeof value;
  if (kind === 'undefined') return {kind};
  if (kind === 'number') {
    if (Object.is(value, -0)) return {kind, special: '-0'};
    if (!Number.isFinite(value)) return {kind, special: String(value)};
  }
  return {kind, value};
};
const results = cases.map(([id, source]) => {
  try {
    const v = vm.runInNewContext(source, Object.create(null), {
      timeout: 500, contextCodeGeneration: {strings: false, wasm: false},
    });
    return {id, ok: true, value: encode(v)};
  } catch (e) {
    return {id, ok: false, error: String(e.name), message: String(e.message)};
  }
});
process.stdout.write(JSON.stringify(results));
"""


def cases():
    inventory = [(feature, source) for feature, sources in FAMILIES.items() for source in sources]
    assert len(inventory) == 100, len(inventory)
    assert len({source for _, source in inventory}) == 100
    return [(f"JS-S{i:03}", feature, source) for i, (feature, source) in enumerate(inventory, 1)]


def run_zig(path, source):
    try:
        p = subprocess.run([path, "eval"], input=source.encode(), capture_output=True, timeout=5)
    except subprocess.TimeoutExpired:
        return {"error": "Zig case exceeded a 5 second execution limit"}
    except OSError as exc:
        return {"available": False, "error": str(exc)}
    if p.returncode or p.stderr:
        return {"error": p.stderr.decode(errors="replace").strip(), "exit": p.returncode,
                "partial_stdout": p.stdout.decode(errors="replace")[:256]}
    try:
        # Parse numeric JSON tokens through float; preserves the sign of -0 as
        # well as Zig's emitted -0e0 spelling. Explicit integer kind isn't used.
        value = json.loads(p.stdout, parse_int=float)
        kind = value.get("kind")
        if kind == "number":
            if set(value) == {"kind", "value"} and type(value["value"]) is float and math.isfinite(value["value"]):
                if value["value"] == 0.0 and math.copysign(1.0, value["value"]) < 0:
                    return {"kind": "number", "special": "-0"}
                return value
            if set(value) == {"kind", "special"} and value["special"] in ("-0", "NaN", "Infinity", "-Infinity"):
                return value
        elif kind in ("null", "undefined") and set(value) == {"kind"}:
            return value
        elif kind == "boolean" and set(value) == {"kind", "value"} and type(value["value"]) is bool:
            return value
        elif kind == "string" and set(value) == {"kind", "value"} and type(value["value"]) is str:
            return value
        return {"error": "invalid Zig tagged-value schema", "observed_value": value}
    except (ValueError, AttributeError, TypeError) as exc:
        return {"error": f"malformed Zig JSON: {exc}"}


def run(zig, node):
    inventory = cases()
    try:
        env = os.environ.copy()
        for var in ("NODE_OPTIONS", "NODE_PATH"):
            env.pop(var, None)
        process = subprocess.run(
            [node, "--input-type=commonjs", "-e", NODE_ORACLE],
            input=json.dumps([(id, source) for id, _, source in inventory], ensure_ascii=False).encode(),
            capture_output=True, timeout=30, check=True, env=env,
        )
        rows = json.loads(process.stdout)
        if [row["id"] for row in rows] != [id for id, _, _ in inventory]:
            raise ValueError("oracle returned missing, extra or reordered results")
    except (OSError, subprocess.SubprocessError, ValueError, TypeError, KeyError) as exc:
        return [{"id": id, "track": "js_semantics", "feature": feature,
                 "status": "not_run", "evidence": "js_reference", "detail": {
                     "source": source, "reason": f"Node oracle unavailable: {exc}"}}
                for id, feature, source in inventory]
    result = []
    for (id, feature, source), reference in zip(inventory, rows, strict=True):
        observed = run_zig(zig, source)
        expected = reference.get("value")
        if observed.get("available") is False:
            status = "not_run"
        elif not reference.get("ok"):
            # These cases target declared semantics. A rejected reference is a
            # test defect, not a pass and not an expected product gap.
            status = "fail"
        elif observed == expected:
            status = "pass"
        else:
            status = "fail"
        result.append({"id": id, "track": "js_semantics", "feature": feature,
                       "status": status, "evidence": "js_reference", "detail": {
                           "source": source, "reference": expected if reference.get("ok") else reference,
                           "observed": observed,
                       }})
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zig", required=True, help="path to installed zig-js-core binary")
    parser.add_argument("--node", default=shutil.which("node") or "node")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    results = run(str(Path(args.zig).resolve()), args.node)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(results, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    summary = Counter(result["status"] for result in results)
    print(f"JS semantics: {dict(sorted(summary.items()))}")
    return int(summary["pass"] != len(results))


if __name__ == "__main__":
    raise SystemExit(main())
