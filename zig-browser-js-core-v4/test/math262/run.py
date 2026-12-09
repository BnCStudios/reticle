"""Run only the fixed and hash-checked primitive Math Test262 fixtures."""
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
    ("f16 tie goes to even", "assert.sameValue(Math.f16round(1.00048828125), 1);"),
    ("f16 just above tie is not double-rounded", "assert.sameValue(Math.f16round(1.0004882812500002), 1.0009765625);"),
    ("f16 tiny negative rounds to negative zero", "assert.sameValue(Math.f16round(-1e-9), -0);"),
    ("f16 midpoint overflow goes to Infinity", "assert.sameValue(Math.f16round(65520), Infinity);"),
    ("hypot does not overflow on large finite inputs", "assert.sameValue(Number.isFinite(Math.hypot(1e308,1e308)),true);"),
    ("hypot keeps tiny subnormals", "assert.sameValue(Math.hypot(5e-324,5e-324),5e-324);"),
    ("BigInt in imul's second operand is rejected", "Math.imul(3,2n);"),
    ("hypot converts all operands before Infinity", "Math.hypot(Infinity,3,2n);"),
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
        if i >= 6:
            ok = (actual == {"error_name": "BigIntTypeError", "assertions": 0, "assertion_failed": False}
                  and ref["assertions"] == 0 and ref["error"] == "TypeError")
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
