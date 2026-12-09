"""Run only the fixed and hash-checked primitive assignment Test262 fixtures."""
import argparse
import hashlib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parents[2] / "zig-browser-compliance-v5" / "standards"))
from run_test262 import invoke, verify_harness
from chromium_test262 import reference_tests, chromium_identity


# Original focused regressions, separate from the upstream cases/count.
CONTROLS = (
    ("simple assignment is right associative and returns inner value", "let a=0;let b=1; assert.sameValue(a = b = 7,7);"),
    ("compound reads left before RHS assignment mutates it", "let a=2;let b=3;assert.sameValue(a += (a=b*=4),14);"),
    ("grouped binding is still assignment target", "let a=4;assert.sameValue(((a)) **= 2,16);"),
    ("compound addition concatenates primitive strings", "let a='yes';assert.sameValue(a+=2,'yes2');"),
    ("compound arithmetic supports BigInt", "let a=5n;a <<= 3n;a ^= 4n;assert.sameValue(a-=2n,42n);"),
    ("short circuit exact result on const binding", "const x=-0;assert.sameValue(x&&=unknown,-0);"),
    ("const write is rejected only after chosen RHS", "const a=1;a &&= 2;"),
    ("mixed BigInt and Number cannot compound", "let a=1n;a+=1;"),
    ("unsupported non-reference LHS reports parse error", "let a=1; (a+1) %= 2;"),
    ("malformed inactive assignment still reports syntax error", "let a=0;a &&= (1 + );"),
    ("unresolved compound LHS precedes RHS evaluation", "missing += missing_rhs;"),
    ("TDZ compound LHS is rejected", "x &&= missing_rhs;let x;"),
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
        actual = invoke(harness, fixture)
        passed = (actual == {"error_name": None, "assertions": n, "assertion_failed": False}
                  and ref["assertions"] == n and ref["error"] is None)
        rows.append(dict(case=case["upstream_path"], status="pass" if passed else "fail",
                         zig=actual, chromium=ref))
    controls_ref = reference_tests(chrome, [dict(id=key, source=source) for key, source in CONTROLS])
    controls = []
    for i, ((key, source), ref) in enumerate(zip(CONTROLS, controls_ref, strict=True)):
        actual = invoke(harness, source.encode())
        failures = (("ImmutableBinding", "TypeError"), ("BigIntTypeError", "TypeError"),
                    ("InvalidSyntax", "SyntaxError"), ("InvalidSyntax", "SyntaxError"),
                    ("MissingBinding", "ReferenceError"), ("MissingBinding", "ReferenceError"))
        if i >= 6:
            zig_error, chromium_error = failures[i - 6]
            ok = (actual == {"error_name": zig_error, "assertions": 0, "assertion_failed": False}
                  and ref["assertions"] == 0 and ref["error"] == chromium_error)
        else:
            ok = (actual == {"error_name": None, "assertions": 1, "assertion_failed": False}
                  and ref["assertions"] == 1 and ref["error"] is None)
        controls.append(dict(control=key, status="pass" if ok else "fail", zig=actual, chromium=ref))
    result = {"test262_revision": manifest["test262_revision"], "chromium_version": version,
              "chromium_sha256": sha, "passed": sum(r["status"] == "pass" for r in rows),
              "total": len(rows), "cases": rows, "original_controls": controls}
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    return int(result["passed"] != result["total"] or any(x["status"] != "pass" for x in controls))


if __name__ == "__main__":
    raise SystemExit(main())
