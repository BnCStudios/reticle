"""Run only the fixed and hash-checked primitive string Test262 fixtures."""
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
    ("trimStart preserves trailing white space", "assert.sameValue('﻿  abc  '.trimStart(),'abc  ');"),
    ("trimEnd preserves leading white space", "assert.sameValue('﻿ abc  '.trimEnd(),'﻿ abc');"),
    ("slice resolves relative Unicode endpoints", "assert.sameValue('😍abc'.slice(-3,-1),'ab');"),
    ("substring swaps endpoints without relative conversion", "assert.sameValue('😍abc'.substring(4,-3),'😍ab');"),
    ("empty search with out-of-range index clamps", "assert.sameValue('😍abc'.indexOf('',Infinity),5);"),
    ("lastIndexOf treats NaN position as omitted", "assert.sameValue('😍ababa'.lastIndexOf('ba',NaN),5);"),
    ("lastIndexOf uses UTF-16 offsets and end clamp", "assert.sameValue('😍ababa'.lastIndexOf('b',4.9),3);"),
    ("BigInt search is converted to string", "assert.sameValue('😍201'.includes(1n,4),true);"),
    ("builtins, grouping and string methods compose", "assert.sameValue((String('  😍abc  ').trim().slice(0,-1)).length,4);"),
    ("position converts null to zero but absent end uses length", "assert.sameValue('x'.endsWith('x',null) || !'x'.endsWith('x'),false);"),
    ("indexOf BigInt position is rejected", "'a'.indexOf('a',1n);"),
    ("slice BigInt end is rejected", "'a'.slice(0,1n);"),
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
        if i >= 10:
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
