"""Run only the fixed and hash-checked direct-function Test262 fixtures."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parents[2] / "zig-browser-compliance-v5" / "standards"))
from run_test262 import verify_harness
from chromium_test262 import reference_tests, chromium_identity


CONTROLS = (
    ("direct function declaration hoists", "assert.sameValue(hoisted(3),6); function hoisted(a){return a*2;}", None, None, None),
    ("caller locals are not inherited dynamically", "let x=2;function f(){return x;}function g(x){return f()+x;}assert.sameValue(g(7),9);", None, None, None),
    ("default can read outer name before body var exists", "let x=8;function f(a=x,b=a+2){var x=99;return b;}assert.sameValue(f(),10);", None, None, None),
    ("undefined activates default but null does not", "function f(a=7){return a;} assert.sameValue(f(undefined)===7 && f(null)===null,true);", None, None, None),
    ("return escapes switch and loop", "function f(x){do{switch(x){case 1:return 12;}}while(absent); } assert.sameValue(f(1),12);", None, None, None),
    ("return followed by line break does not execute expression", "let touched=0;function f(){return\n++touched;}assert.sameValue(f()===undefined && touched===0,true);", None, None, None),
    ("finite recursion has lexical parameters", "function f(n){if(n<2)return 1;return n*f(n-1);}assert.sameValue(f(3),6);", None, None, None),
    ("formal length and type are distinct from body", "function f(a,b=5,c){}assert.sameValue(typeof ((f)) === 'function' && f.length===1,true);", None, None, None),
    ("function strict mode does not leak to script", "function f(){'use strict';return 1;}assert.sameValue(077+f(),64);", None, None, None),
    ("forward default parameter remains TDZ", "function f(x=y,y=2){return x;}f();", "MissingBinding", "runtime", "ReferenceError"),
    ("strict body rejects strict assignment target", "function f(){'use strict'; eval = 3;}", "InvalidSyntax", "parse", "SyntaxError"),
    ("local lexical declaration cannot redeclare parameter", "function f(a){let a=2;} f(1);", "DuplicateBinding", "parse", "SyntaxError"),
)


def read_locked(name, digest):
    path = (ROOT / name).resolve()
    if path.parent != ROOT:
        raise ValueError("unapproved fixture path")
    raw = path.read_bytes()
    if len(raw) > 8192 or hashlib.sha256(raw).hexdigest() != digest:
        raise ValueError(f"fixture hash/size mismatch: {name}")
    return raw


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--harness", required=True, type=Path)
    parser.add_argument("--chromium", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--baseline", required=True, type=Path)
    args = parser.parse_args()
    manifest = json.loads((ROOT / "manifest.json").read_bytes())
    read_locked("LICENSE", manifest["license_sha256"])
    cases = manifest["cases"]
    baseline = json.loads(args.baseline.read_bytes())
    prior = {item["path"] for item in baseline["eligible_cases"]}
    ids = {item["upstream_path"] for item in cases}
    if len(prior) != manifest["legacy_count"] or baseline["paired_matches"] != manifest["legacy_count"] or baseline["revision"] != manifest["test262_revision"] or len(ids) != len(cases) or prior & ids:
        raise ValueError("function fixture catalog must be independently pinned and disjoint from the frozen roster")
    raw_fixtures = [read_locked(case["file"], case["sha256"]) for case in cases]
    loaded = [b'"use strict";\n' + raw if case["mode"] == "strict" else raw
              for case, raw in zip(cases, raw_fixtures, strict=True)]
    harness = str(args.harness.resolve())
    verify_harness(harness)
    chrome, version, sha = chromium_identity(args.chromium, "158.0.8127.107")
    if sha != "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614":
        raise ValueError("unapproved Chromium executable")
    paired = reference_tests(chrome, [
        {"id": case["upstream_path"], "source": fixture.decode()}
        for case, fixture in zip(cases, loaded, strict=True)
    ])
    rows = []
    for case, fixture, ref in zip(cases, loaded, paired, strict=True):
        n = case["assertions"]
        proc = subprocess.run([harness, "--phase-json"], input=fixture, capture_output=True,
                              check=True, timeout=3, cwd=ROOT)
        if proc.stderr or len(proc.stdout) > 512:
            raise ValueError("invalid native phase response")
        actual = json.loads(proc.stdout)
        n = case["assertions"]
        phase = "parse" if case["parse_negative"] else None
        passed = (actual == {"error_name": "InvalidSyntax" if phase else None, "assertions": n, "assertion_failed": False, "phase": phase}
                  and ref["assertions"] == n and ref["error"] == ("SyntaxError" if phase else None))
        rows.append(dict(case=case["upstream_path"], source_sha256=case["sha256"], mode=case["mode"],
                         status="pass" if passed else "fail", zig=actual, chromium=ref))
    controls_ref = reference_tests(chrome, [dict(id=key, source=source) for key, source, *_ in CONTROLS])
    controls = []
    for (key, source, zig_error, phase, chromium_error), ref in zip(CONTROLS, controls_ref, strict=True):
        proc = subprocess.run([harness, "--phase-json"], input=source.encode(), capture_output=True, check=True, timeout=3, cwd=ROOT)
        if proc.stderr or len(proc.stdout) > 512:
            raise ValueError("invalid native phase response")
        actual = json.loads(proc.stdout)
        n = 0 if phase else 1
        ok = (actual == {"error_name": zig_error, "assertions": n, "assertion_failed": False, "phase": phase}
              and ref["assertions"] == n and ref["error"] == chromium_error)
        controls.append(dict(control=key, status="pass" if ok else "fail", zig=actual, chromium=ref))
    result = {"test262_revision": manifest["test262_revision"], "chromium_version": version,
              "chromium_sha256": sha, "passed": sum(r["status"] == "pass" for r in rows),
              "total": len(rows), "cases": rows, "original_controls": controls,
              "baseline_disjoint": True, "baseline_count": len(prior)}
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    return int(result["passed"] != result["total"] or any(x["status"] != "pass" for x in controls))


if __name__ == "__main__":
    raise SystemExit(main())
