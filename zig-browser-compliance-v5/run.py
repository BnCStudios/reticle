"""Plan, execute and audit 500 unique browser-development cases."""
from __future__ import annotations

import argparse
from collections import Counter
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
STATUSES = ("pass", "fail", "gap", "unsupported", "not_run")

@dataclass(frozen=True)
class Lane:
    name: str
    prefix: str
    script: str
    executable: str
    evidence: frozenset[str]

    def ids(self):
        return {f"{self.prefix}{i:03d}" for i in range(1, 101)}

LANES = (
    Lane("JavaScript semantics", "JS-S", "js_semantics.py", "js",
         frozenset({"js_reference"})),
    Lane("JavaScript limits and errors", "JS-L", "js_limits.py", "js",
         frozenset({"zig_contract", "js_reference"})),
    Lane("CSS cascade and document rules", "CSS-C", "css_cascade.py", "css",
         frozenset({"zig_contract"})),
    Lane("CSS independent reference", "CSS-R", "css_reference.py", "css",
         frozenset({"css_reference", "browser_reference"})),
    Lane("CSS + JS page integration", "INT", "integration.py", "page",
         frozenset({"zig_integration"})),
)
BINARIES = {
    "js": ("zig-browser-js-core-v4", "zig-js-core"),
    "css": ("zig-browser-css-intake", "zig-css-intake"),
    "page": ("zig-browser-styled-runtime-v3", "zig-styled-browser"),
}

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def validate(lane, rows):
    if not isinstance(rows, list) or len(rows) != 100:
        raise ValueError("lane must provide exactly 100 rows")
    ids = set()
    valid = []
    for row in rows:
        if not isinstance(row, dict):
            raise ValueError("case is not an object")
        key = row.get("id")
        if not isinstance(key, str) or key not in lane.ids() or key in ids:
            raise ValueError(f"invalid or duplicate case identity: {key!r}")
        ids.add(key)
        status = row.get("status")
        if status not in STATUSES:
            raise ValueError(f"{key}: invalid status")
        evidence = row.get("evidence")
        if not isinstance(evidence, str) or evidence not in lane.evidence:
            raise ValueError(f"{key}: invalid evidence for lane")
        feature = row.get("feature")
        if not isinstance(feature, str) or not feature.strip() or len(feature) > 256:
            raise ValueError(f"{key}: invalid feature")
        detail = row.get("detail") or row.get("reason") or ""
        if not isinstance(detail, str):
            detail = json.dumps(detail, sort_keys=True, ensure_ascii=False)
        if status != "pass" and not detail.strip():
            raise ValueError(f"{key}: non-pass needs an explanation")
        valid.append({"id": key, "track": lane.name, "feature": feature, "status": status,
                      "evidence": evidence, "detail": detail[:1800]})
    if ids != lane.ids():
        raise ValueError("lane omitted planned cases")
    return sorted(valid, key=lambda row: row["id"])

def unresolved(lane, reason):
    # Synthetic entries represent missing run evidence only and cannot be printed as passes.
    return [{"id": key, "track": lane.name, "feature": "Run could not produce case evidence",
             "status": "not_run", "evidence": None, "detail": reason[:1200]}
            for key in sorted(lane.ids())]

def run_lane(lane, bins, chromium):
    script = HERE / lane.script
    if not script.is_file():
        return unresolved(lane, "This test lane is not present."), False
    if not bins[lane.executable].is_file():
        return unresolved(lane, "The Zig executable for this lane is not installed."), False
    with TemporaryDirectory(prefix="zig-case-") as td:
        path = Path(td) / "lane.json"
        cmd = [sys.executable, "-B", str(script), "--zig", str(bins[lane.executable]),
               "--output", str(path)]
        if lane.prefix == "CSS-R" and chromium:
            cmd += ["--chromium", str(chromium)]
        try:
            proc = subprocess.run(cmd, capture_output=True, cwd=HERE, timeout=180)
            if not path.is_file() or path.stat().st_size > 5_000_000:
                raise ValueError(f"producer exited {proc.returncode} with missing/oversized report")
            rows = validate(lane, json.loads(path.read_bytes()))
            if proc.returncode and not any(row["status"] != "pass" for row in rows):
                raise ValueError(f"producer exited {proc.returncode} despite reporting all pass")
            return rows, True
        except (OSError, TypeError, ValueError, subprocess.TimeoutExpired) as error:
            return unresolved(lane, f"Invalid/incomplete producer evidence: {error}"), False

def summarize(rows):
    counts = Counter(row["status"] for row in rows)
    lanes = {}
    for lane in LANES:
        selected = [r for r in rows if r["track"] == lane.name]
        lanes[lane.name] = {
            "status": {s:sum(x["status"]==s for x in selected) for s in STATUSES},
            "evidence": dict(sorted(Counter(r["evidence"] or "none" for r in selected).items())),
        }
    return {
        "status": {s:counts[s] for s in STATUSES},
        "total": len(rows),
        "lanes": lanes,
        "browser_reference": sum(r["evidence"]=="browser_reference" and r["status"] in {"pass","fail","gap"}
                                 for r in rows),
        "browser_reference_pass": sum(r["evidence"]=="browser_reference" and r["status"]=="pass"
                                      for r in rows),
    }

def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", metavar="ZIG", type=Path,
                        help="build the three native ReleaseSafe entry points first")
    parser.add_argument("--chromium", type=Path,
                        help="optional trusted browser binary; normal default sandbox only")
    parser.add_argument("--output", default=Path("results.json"), type=Path)
    parser.add_argument("--require-browser", action="store_true",
                        help="require all 100 independent CSS browser cases to actually pass")
    for name, (directory, exe) in BINARIES.items():
        parser.add_argument("--"+name, type=Path, default=ROOT/directory/"zig-out/bin"/exe)
    args = parser.parse_args(argv)
    if args.build:
        zig = args.build.resolve()
        for name, (directory, _) in BINARIES.items():
            result = subprocess.run([zig, "build", "-Doptimize=ReleaseSafe", "-j2"],
                                    cwd=ROOT/directory, timeout=240)
            if result.returncode:
                print(f"{name} build failed; no old binaries were used", file=sys.stderr)
                return 2
    bins = {name:getattr(args,name).resolve() for name in BINARIES}
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(max_workers=5) as pool:
        results = list(pool.map(lambda lane:run_lane(lane, bins, args.chromium), LANES))
    rows = [row for results_, _ in results for row in results_]
    if len(rows) != 500 or len({r["id"] for r in rows}) != 500:
        raise AssertionError("plan is not exactly 500 unique case IDs")
    summary = summarize(rows)
    hashes = {}
    for name, binary in bins.items():
        if binary.is_file():
            hashes[name] = sha(binary)
    report = {"schema":1, "suite":"zig-browser-compliance-500", "summary":summary,
              "verified_lane_reports":sum(ok for _,ok in results),
              "native_binary_sha256":hashes,
              "test_source_sha256": {lane.script:sha(HERE/lane.script) for lane in LANES
                                     if (HERE/lane.script).is_file()},
              "cases":rows}
    output = args.output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    temp = output.with_name(output.name+".tmp")
    temp.write_text(json.dumps(report, ensure_ascii=False, indent=2)+"\n", encoding="utf-8")
    temp.replace(output)
    print(json.dumps(summary))
    if not all(ok for _,ok in results) or summary["status"]["not_run"]:
        return 2
    if summary["status"]["fail"]:
        return 1
    if args.require_browser and summary["browser_reference_pass"] != 100:
        return 3
    return 0

if __name__ == "__main__":
    sys.exit(main())
