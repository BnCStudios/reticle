"""Optional dev-only Node oracle over fixed, harmless source fixtures."""
import argparse
import json
import subprocess
from pathlib import Path

CASES = {
    "number-precedence": "1 + 2 * 3 / 2 - 4",
    "left-association": "(100 - 20 - 3) / 7",
    "signed-zero": "1 / (-0 % 2)",
    "signed-remainder": "(-7 % 5) * (7 % -5)",
    "numeric-specials": "0 / 0",
    "strict-equality": "0 !== '0' && null !== undefined && (0/0) !== (0/0)",
    "truthiness": "false || 0 || '' || (0/0) || 'selected'",
    "operand-return": "12 && 5",
    "utf8-escapes": r"'é' === '\xE9' && '👋' === '\uD83D\uDC4B'",
    "escaped-string-value": r"'first\n' + '\tsecond'",
    "mutable-branched-state": "let a = 1; if (a > 0) { a = a + 3; } else { a = 0; } a",
    "lexical-shadow": "let a = 8; let b; { const a = 6; b = a; } 10*a + b",
    "lexical-early-error": "let a = 8; { a; let a = 6; }",
    "initializer-early-error": "let a = a;",
    "mutable-uninitialized": "let value; value",
    "conditional-branch-precedence": "1 > 0 || false ? false ? 2 : 5 : 6",
    "explicit-null": "null",
    "immutable-assignment-error": "const a = 1; a = 2;",
}
WRAPPER = r"""const vm = require('node:vm'), fs = require('node:fs');
try {
  const value = vm.runInNewContext(fs.readFileSync(0, 'utf8'), Object.create(null), {timeout: 100});
  const kind = value === null ? 'null' : typeof value;
  const result = {kind};
  if (kind==='number' && !Number.isFinite(value)) result.special=String(value);
  else if (kind!=='null' && kind!=='undefined') result.value = value;
  console.log(JSON.stringify(result));
} catch (err) {console.log(JSON.stringify({error:err.name}));}"""
MAPPED = {"MissingBinding": "ReferenceError", "ImmutableBinding": "TypeError"}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zig", required=True, type=Path)
    parser.add_argument("--node", default="node")
    args = parser.parse_args()
    for name, script in CASES.items():
        expected = subprocess.run([args.node, "-e", WRAPPER], input=script.encode(),
                                  capture_output=True, timeout=3, check=True)
        exact = json.loads(expected.stdout)
        actual = subprocess.run([args.zig.resolve(), "eval"], input=script.encode(),
                                capture_output=True, timeout=3)
        if actual.returncode:
            assert actual.stdout == b"", name
            error = actual.stderr.decode().strip().removeprefix("zig-js-core: ")
            observed = {"error": MAPPED.get(error, error)}
        else:
            assert not actual.stderr, name
            observed = json.loads(actual.stdout)
        if observed != exact:
            raise SystemExit(f"mismatch {name}: got {observed}, expected {exact}")
        print("PASS", name)
    print(f"{len(CASES)} fixed fixtures matched the local Node oracle; no general compatibility claim.")

if __name__ == "__main__":
    main()
