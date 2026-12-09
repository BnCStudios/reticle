"""Run the fixed, hash-pinned Test262 subset in the pinned local Chromium."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from run_test262 import ROOT, MANIFEST, locked

sys.path.insert(0, str(ROOT.parent))
from chromium_gate import chromium_identity, run_zig
from css_reference import Output

TARGETS = (
    ("integer separator (JS-L040 source)", "1_000", {"kind":"number","value":1000}),
    ("fraction and exponent separators", ".2_5e+0_3", {"kind":"number","value":250}),
    ("all decimal components", "1_2.5_0e+0_2", {"kind":"number","value":1250}),
    ("leading zero in fraction", "0.1_0", {"kind":"number","value":0.1}),
    ("trailing separator", "1_", "SyntaxError"),
    ("consecutive separators", "1__0", "SyntaxError"),
    ("separator before decimal point", "1_.2", "SyntaxError"),
    ("separator after decimal point", "1._2", "SyntaxError"),
    ("trailing fraction separator", "1.2_", "SyntaxError"),
    ("separator at exponent start", "1e_2", "SyntaxError"),
    ("separator after exponent sign", "1e+_2", "SyntaxError"),
    ("trailing exponent separator", "1e2_", "SyntaxError"),
    ("consecutive exponent separators", "1e2__3", "SyntaxError"),
    ("separator after leading zero", "0_1", "SyntaxError"),
)
RADIX_UNARY_TARGETS = (
    ("typeof primitive", "typeof null", {"kind":"string","value":"object"}),
    ("typeof unresolved groups", "typeof ((absent))", {"kind":"string","value":"undefined"}),
    ("typeof uninitialized binding", "typeof value; let value = 0", "ReferenceError"),
    ("typeof evaluates compound operand", "typeof (absent + 1)", "ReferenceError"),
    ("void evaluates operand", "void absent", "ReferenceError"),
    ("void returns undefined", "void (10 + 20)", {"kind":"undefined"}),
    ("negative hexadecimal", "-0xf_f", {"kind":"number","value":-255}),
    ("upper-case octal and binary", "0O7_3 + 0B1_01", {"kind":"number","value":64}),
    ("radix rounds ties down to even", "0x20000000000001", {"kind":"number","value":9007199254740992}),
    ("radix rounds ties up to even", "0x20000000000003", {"kind":"number","value":9007199254740996}),
    ("radix sticky rounds above tie", "0x40000000000003", {"kind":"number","value":18014398509481988}),
    ("radix carry rounds exponent", "0x3fffffffffffff", {"kind":"number","value":18014398509481984}),
    ("radix overflow", "0x1" + "0"*256, {"kind":"number","special":"Infinity"}),
    ("radix long leading zeroes", "0x" + "0"*300 + "f", {"kind":"number","value":15}),
    ("radix rejects invalid digit", "0b102", "SyntaxError"),
    ("radix rejects invalid separator", "0o7_8", "SyntaxError"),
)
SCRIPT = """
const output = input.map(item => {
  const frame = document.createElement("iframe");
  document.body.append(frame);
  const realm = frame.contentWindow;
  let assertions = 0;
  // These pinned files use only sameValue, throws and one top-level runtime negative.
  realm.assert = Object.assign(function(value) {
    assertions++;
    if (value !== true) throw new realm.Error("assert expected true");
  }, {
    notSameValue(a, b) {
      assertions++;
      if (Object.is(a, b)) throw new realm.Error("notSameValue failed");
    },
    sameValue(a, b) {
      assertions++;
      if (!Object.is(a, b)) throw new Error("sameValue failed");
    },
    throws(constructor, fn) {
      assertions++;
      try { fn(); }
      catch (error) {
        if (Object.getPrototypeOf(error) === constructor.prototype) return;
        throw new Error("throws received unexpected error class");
      }
      throw new Error("throws received no error");
    },
  });
  try {
    const value = realm.eval(item.source);
    const result = {id:item.id, assertions, error:null};
    if (item.target) result.value = typeof value === "number" && !Number.isFinite(value)
      ? {kind:typeof value, special:String(value)}
      : {kind:typeof value, value};
    return result;
  } catch (error) {
    return {id:item.id, assertions, error:String(error.name)};
  } finally {
    frame.remove();
  }
});
document.querySelector("pre").textContent = JSON.stringify(output);
"""


def reference_tests(executable, selected):
    data = json.dumps(selected, ensure_ascii=True).replace("<", "\\u003c")
    with TemporaryDirectory(prefix="chromium-test262-") as temp:
        directory = Path(temp)
        page = directory / "trusted-test262-fixtures.html"
        page.write_text(
            "<!doctype html><meta charset=utf-8><body><pre id=css-result></pre><script>const input="
            + data + ";\n" + SCRIPT + "</script>", encoding="utf-8",
        )
        process = subprocess.run(
            [str(executable), "--headless", "--dump-dom", "--disable-background-networking",
             "--no-first-run", "--no-default-browser-check", "--disable-sync",
             f"--user-data-dir={directory/'profile'}", page.as_uri()],
            capture_output=True, encoding="utf-8", check=True, timeout=45,
        )
    parser = Output()
    parser.feed(process.stdout)
    rows = json.loads(parser.data)
    if not isinstance(rows, list) or [x["id"] for x in rows] != [x["id"] for x in selected]:
        raise ValueError("incomplete/malformed Chromium fixture report")
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chromium", required=True, type=Path)
    parser.add_argument("--expected-version", required=True)
    parser.add_argument("--zig", required=True, type=Path, help="native zig-js-core executable")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    executable, version, digest = chromium_identity(args.chromium, args.expected_version)
    manifest = json.loads(MANIFEST.read_bytes())
    locked(manifest["license_file"], manifest["license_sha256"])
    selected = [dict(id=x["upstream_path"], source=locked(x["local_file"],x["sha256"]).decode())
                for x in manifest["cases"]]
    selected += [dict(id=name, source=source, target=True) for name,source,_ in (*TARGETS, *RADIX_UNARY_TARGETS)]
    rows = reference_tests(executable, selected)
    # Chromium expectations for the native assertions that do not yet map 1:1.
    runtime_negative = "test/language/statements/let/global-use-before-initialization-in-declaration-statement.js"
    callback_gap = "test/language/statements/const/block-local-use-before-initialization-in-prior-statement.js"
    overrides = {runtime_negative: ("ReferenceError", 0), callback_gap: (None, 1)}
    expected = [overrides.get(item["upstream_path"], (item.get("chromium_error"), item["assertions"]))
                for item in manifest["cases"]]
    tests=[]
    for row, (error, assertions), upstream in zip(rows[:len(expected)],expected,manifest["cases"],strict=True):
        passed = row == dict(id=upstream["upstream_path"], assertions=assertions, error=error)
        tests.append(dict(source_sha256=upstream["sha256"], observed=row, pass_check=passed))
    targeted=[]
    native_path=str(args.zig.resolve())
    for row, (name, source, want) in zip(rows[len(expected):],(*TARGETS,*RADIX_UNARY_TARGETS),strict=True):
        actual=run_zig(native_path,source)
        if isinstance(want,dict):
            match = row.get("error") is None and row.get("value")==want and actual==want
        else:
            rejection = {
                "SyntaxError": {"zig-js-core: InvalidSyntax", "zig-js-core: UnsupportedSyntax"},
                "ReferenceError": {"zig-js-core: MissingBinding"},
            }
            match = (row.get("error") == want and actual.get("error") in rejection[want]
                     and actual.get("exit") == 1 and actual.get("partial_stdout") == "")
        targeted.append(dict(id=name,source=source,chromium=row,native=actual,match=match))
    report={"chromium_version":version,"chromium_launcher_sha256":digest,"upstream_revision":manifest["revision"],
            "scope":"Pinned exact-source Test262 sample in fresh browser frames; mode-neutral, not full Test262.",
            "test262_chromium":tests,"targeted_decimal_pairings":targeted[:len(TARGETS)],
            "targeted_radix_and_unary_pairings":targeted[len(TARGETS):]}
    args.output.write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n",encoding="utf-8")
    return int(not all(x["pass_check"] for x in tests) or not all(x["match"] for x in targeted))

if __name__=="__main__":
    sys.exit(main())
