"""Run only the fixed and hash-checked nullish-coalescing Test262 fixtures."""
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
        if case["parse_negative"]:
            passed = (actual == {"error_name": "InvalidSyntax", "assertions": 0, "assertion_failed": False, "phase": "parse"}
                      and ref["assertions"] == 0 and ref["error"] == "SyntaxError")
        else:
            passed = (actual == {"error_name": None, "assertions": n, "assertion_failed": False, "phase": None}
                      and ref["assertions"] == n and ref["error"] is None)
        rows.append(dict(case=case["upstream_path"], status="pass" if passed else "fail",
                         zig=actual, chromium=ref))
    result = {"test262_revision": manifest["test262_revision"], "chromium_version": version,
              "chromium_sha256": sha, "passed": sum(r["status"] == "pass" for r in rows),
              "total": len(rows), "cases": rows}
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    return int(result["passed"] != result["total"])


if __name__ == "__main__":
    raise SystemExit(main())
