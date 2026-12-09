"""Development-only independent oracle; runs a fixed, benign source corpus."""
import json
from pathlib import Path
import subprocess
import sys

CASES = [
    ("precedence", "2 + 3 * 5"), ("grouping", "(2 + 3) * 5"),
    ("comments", "/* answer */ 8 + 3 // fixture"), ("remainder", "-5 % 3"),
    ("scoped-shadow", "const x = 3; { let x = 4; x = 9; } x"),
    ("branch", "let x = 1; if (x > 3) { x = 2; } else { x = 4; } x"),
    ("unary", "!''"), ("logical-shortcut", "false && missing(); '' || 'fallback'"),
    ("numeric-equality", "-0 === 0"), ("strict-types", "1 !== '1'"),
    ("unicode", r"'\xE9' + '\u0020' + '\uD83D\uDC4B'"),
    ("escape", r"'a\0b'"), ("undefined", "let x; x"), ("null", "null"),
    ("infinity", "1 / 0"), ("nan", "0 % 0"),
    ("bad-let", "let x = ;"), ("const-write", "const x = 2; x = 3;"),
    ("undefined-reference", "{ let local = 3; } local"),
    ("malformed-string", "'unterminated"),
]

NODE = r"""
const vm = require('node:vm');
const read = require('node:fs').readFileSync;
const fixtures = JSON.parse(read(0, 'utf8'));
const normalize = v => {
  const kind = typeof v;
  if (v === null) return {kind:'null'};
  if (v === undefined) return {kind};
  if (kind === 'number' && !Number.isFinite(v)) return {kind,special:String(v)};
  return {kind,value:v};
};
process.stdout.write(JSON.stringify(fixtures.map(([id,source])=>{
  try { return {id,status:'ok',result:normalize(vm.runInNewContext(source, Object.create(null), {timeout:100,contextCodeGeneration:{strings:false,wasm:false}}))}; }
  catch(error) { return {id,status:'rejected'}; }
})));
"""

def run(zig):
    reference = json.loads(subprocess.run(["node", "-e", NODE],
                                          input=json.dumps(CASES).encode(), capture_output=True,
                                          check=True, timeout=10).stdout)
    assert [r["id"] for r in reference] == [x[0] for x in CASES]
    for (key, source), expected in zip(CASES, reference):
        native = subprocess.run([str(Path(zig).resolve()), "eval"], input=source.encode(),
                                capture_output=True, timeout=4)
        if expected["status"] == "ok":
            assert native.returncode == 0 and not native.stderr, (key, native.stderr)
            assert json.loads(native.stdout) == expected["result"], (key, native.stdout, expected)
        else:
            assert native.returncode == 1 and not native.stdout and native.stderr, key
    print(f"PASS: {len(CASES)} fixed positive/negative fixtures agree with the independent Node oracle.")

if __name__ == "__main__":
    run(sys.argv[1])
