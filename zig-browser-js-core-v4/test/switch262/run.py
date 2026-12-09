"""Run only the fixed and hash-checked switch Test262 fixtures."""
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
    ("default search checks later cases", "let a=0;switch(3){case 1:a=1;break;default:a=2;break;case 3:a=3;}assert.sameValue(a,3);", None, None, None),
    ("fallback selector order precedes default and fallthrough", "let s='';switch('miss'){case(s+='a'):break;default:s+='b';case(s+='c'):s+='d';}assert.sameValue(s,'acbd');", None, None, None),
    ("selector evaluation stops on exact match, body still falls through", "let a='';switch(1){case 1:a+='a';case(a+='wrong'):a+='b';}assert.sameValue(a,'ab');", None, None, None),
    ("signed zero matches and NaN misses", "let n=0;switch(-0){case 0:n+=2;break;}switch(NaN){case NaN:n=99;break;default:n+=3;}assert.sameValue(n,5);", None, None, None),
    ("BigInt does not match Number", "let n=0;switch(2n){case 2:n=99;break;case 2n:n=2;break;}assert.sameValue(n,2);", None, None, None),
    ("preserve enclosing loop continue and consume switch break", "let n=0;for(let i=0;i<4;i++){switch(i){case 0:continue;case 2:break;default:n+=10;}n++;}assert.sameValue(n,23);", None, None, None),
    ("shared lexical case scope starts after discriminant", "let x=1;let y=0;switch(x){case 1:let x=4;case 2:y=x;break;}assert.sameValue(x*10+y,14);", None, None, None),
    ("primitive discriminant evaluated once", "let x=0;switch(++x){case 0:break;case 1:break;default:x=99;}assert.sameValue(x,1);", None, None, None),
    ("no selected clause does not publish state change", "let x=0;switch(false){case 0:x=99;}assert.sameValue(x,0);", None, None, None),
    ("duplicate default is rejected", "switch(0){default:;default:;}", "InvalidSyntax", "parse", "SyntaxError"),
    ("continue has no target in a standalone switch", "switch(0){default:continue;}", "InvalidSyntax", "parse", "SyntaxError"),
    ("case label sees shared declaration TDZ", "let x=0;switch(x){case x:let x=1;}", "MissingBinding", "runtime", "ReferenceError"),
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
    args = parser.parse_args()
    manifest = json.loads((ROOT / "manifest.json").read_bytes())
    read_locked("LICENSE", manifest["license_sha256"])
    cases = manifest["cases"]
    loaded = [read_locked(case["file"], case["sha256"]) for case in cases]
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
        passed = (actual == {"error_name": case["zig_error"], "assertions": 0, "assertion_failed": False, "phase": case["phase"]}
                  and ref["assertions"] == 0 and ref["error"] == case["chromium_error"])
        rows.append(dict(case=case["upstream_path"], status="pass" if passed else "fail",
                         zig=actual, chromium=ref))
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
              "total": len(rows), "cases": rows, "original_controls": controls}
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    return int(result["passed"] != result["total"] or any(x["status"] != "pass" for x in controls))


if __name__ == "__main__":
    raise SystemExit(main())
