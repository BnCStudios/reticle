"""Run byte-pinned explicit exception fixtures in Zig and a pinned Chromium."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parents[2] / "zig-browser-compliance-v5" / "standards"))
from run_test262 import verify_harness
from chromium_test262 import chromium_identity, reference_tests


def locked(name, digest):
    file = (ROOT / name).resolve()
    if file.parent != ROOT:
        raise ValueError("fixture path escaped its root")
    source = file.read_bytes()
    if len(source) > 8192 or hashlib.sha256(source).hexdigest() != digest:
        raise ValueError(f"changed fixture bytes: {name}")
    return source


def invoke(executable, source):
    result = subprocess.run([executable, "--phase-json"], input=source.encode(),
                            capture_output=True, check=True, timeout=3, cwd=ROOT)
    if result.stderr or len(result.stdout) > 512:
        raise ValueError("bad native harness response")
    return json.loads(result.stdout)


def matches(actual, ref, kind, n):
    return (actual["error_name"] in {"InvalidSyntax", "DuplicateBinding"} if kind == "syntax"
            else actual["error_name"] is None) and (
        actual["phase"] == ("parse" if kind == "syntax" else None)
        and not actual["assertion_failed"] and actual["assertions"] == n and ref["assertions"] == n
        and ref["error"] == ("SyntaxError" if kind == "syntax" else None)
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for parameter in ("baseline", "harness", "chromium", "output"):
        parser.add_argument("--" + parameter, type=Path, required=True)
    args = parser.parse_args()
    manifest = json.loads((ROOT / "manifest.json").read_bytes())
    baseline = json.loads(args.baseline.read_bytes())
    prior = {i["path"] for i in baseline["eligible_cases"]}
    functions = json.loads((ROOT.parent / "functions262" / "report.json").read_bytes())
    prior.update(x["case"] for x in functions["cases"] if x["status"] == "pass")
    ids = {case["path"] for case in manifest["cases"]}
    if len(prior) != 433 or baseline["paired_matches"] != 399 or ids & prior or len(ids) != len(manifest["cases"]):
        raise ValueError("exact cohort must be disjoint from the prior 433")
    if baseline["revision"] != manifest["test262_revision"] or functions["test262_revision"] != manifest["test262_revision"]:
        raise ValueError("Test262 pins disagree")
    locked("LICENSE", manifest["license_sha256"])
    executable = str(args.harness.resolve())
    verify_harness(executable)
    chromium, version, digest = chromium_identity(args.chromium, "158.0.8127.107")
    if digest != "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614":
        raise ValueError("Chromium SHA mismatch")
    files, jobs = [], []
    for item in manifest["cases"]:
        raw = locked(item["file"], item["sha256"])
        blob = hashlib.sha1(f"blob {len(raw)}\0".encode() + raw).hexdigest()
        if blob != item["blob"]:
            raise ValueError("Git blob mismatch")
        rows = []
        for mode in item["modes"]:
            source = ('"use strict";\n' if mode == "strict" else "") + raw.decode()
            jobs.append({"id": item["path"] + "#" + mode, "source": source})
            rows.append(dict(mode=mode))
        files.append(dict(case=item["path"], source_sha256=item["sha256"], git_blob=blob,
                          kind=item["kind"], modes=rows))
    controls = json.loads((ROOT / "controls.json").read_text())
    refs = iter(reference_tests(chromium, jobs + [
        dict(id=c["name"], source=c["source"]) for c in controls
    ]))
    for item, result in zip(manifest["cases"], files, strict=True):
        raw = locked(item["file"], item["sha256"]).decode()
        for row in result["modes"]:
            source = ('"use strict";\n' if row["mode"] == "strict" else "") + raw
            zig, chrome = invoke(executable, source), next(refs)
            row.update(zig=zig, chromium=chrome, status="pass" if matches(
                zig, chrome, item["kind"], item["assertions"]
            ) else "fail")
        result["status"] = "pass" if all(r["status"] == "pass" for r in result["modes"]) else "fail"
    for control in controls:
        zig, chrome = invoke(executable, control["source"]), next(refs)
        kind = control.get("kind", "positive")
        n = 0 if kind == "syntax" else control.get("assertions", 1)
        control.update(zig=zig, chromium=chrome, status="pass" if matches(
            zig, chrome, kind, n
        ) else "fail")
    result = dict(test262_revision=manifest["test262_revision"], chromium_version=version,
                  chromium_sha256=digest, passed=sum(r["status"] == "pass" for r in files),
                  total=len(files), baseline_disjoint=True, baseline_count=len(prior),
                  cases=files, original_controls=controls)
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    return int(any(r["status"] != "pass" for r in files + controls))


if __name__ == "__main__":
    raise SystemExit(main())
