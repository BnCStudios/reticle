"""Replay all flex-path cases in the sealed script-free WPT roster."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from functools import partial
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
from xml.etree.ElementTree import ParseError

standards = next(
    (candidate for ancestor in Path(__file__).resolve().parents
     for candidate in (ancestor, ancestor / "zig-browser-compliance-v5" / "standards")
     if (candidate / "wide_css.py").is_file()),
    None,
)
if standards is None:
    raise RuntimeError("Cannot locate the pinned CSS profile helpers.")
sys.path.insert(0, str(standards))
from wide_css import REVISION, git_blobs, pair_status, safety, verified_bytes, zig_pixels

ROSTER_SHA = "c6dda352efba082e3e48b9003ed941fbb5e260cf2a78af676168410272455be1"
PROFILE = ("--certify-static", "--standards-body-flow")
SIDES = ("test", "reference")
PATH_PATTERN = re.compile(r"(^|[/_.-])flex(?:box|ible)?($|[/_.-])", re.I)
CANONICAL_PREFIX = "css/css-flexbox/"


def digest(raw):
    return sha256(raw).hexdigest()


def execute(row, native, source, rasterizer, blobs):
    with TemporaryDirectory(prefix="zig-flex-wpt-") as temp:
        bodies = []
        # Reverify both committed Git blob identities and static safety before
        # starting either native subprocess. No scripts or unsealed cases.
        for side in SIDES:
            meta = blobs[row[side]]
            if meta[1] != row[side + "_blob"]:
                raise ValueError(f"Sealed Git identity changed for {row[side]}")
            body = verified_bytes(source / row[side], meta)
            if safety(body):
                raise ValueError(f"Not an admitted script-free case: {row[side]}")
            bodies.append(body)
        attempts = []
        for body, side in zip(bodies, SIDES, strict=True):
            try:
                shot = zig_pixels(native, rasterizer, body, Path(temp), side, native_args=PROFILE)
            except (OSError, ValueError, KeyError, ParseError, subprocess.SubprocessError) as error:
                shot = {"status": "error", "stage": "native_or_raster", "error": type(error).__name__}
            attempts.append(shot)
    refused = {s: v for s, v in zip(SIDES, attempts, strict=True) if isinstance(v, dict)}
    if refused:
        status = "error" if any(v["status"] == "error" for v in refused.values()) else "unsupported"
        outcome = {"status": status, "details": refused}
    else:
        outcome = pair_status(*attempts, row["operator"])
    return {**row, "standards_body": outcome}


def count(results):
    errors = Counter()
    has = Counter()
    for row in results:
        details = row["standards_body"].get("details", {})
        unique = {entry.get("error", "unknown") for entry in details.values()}
        errors.update(unique)
        for side in SIDES:
            if side not in details:
                has[side] += 1
    return {
        "selected": len(results),
        "native": dict(Counter(r["standards_body"]["status"] for r in results)),
        "native_rasterized_sides": {s: has[s] for s in SIDES},
        "chromium_archived": dict(Counter(r["chromium"]["status"] for r in results)),
        "both_match_upstream_relationship": sum(
            r["chromium"]["status"] == r["standards_body"]["status"] == "pass"
            for r in results
        ),
        "native_mismatch_with_chromium_pass": sum(
            r["chromium"]["status"] == "pass" and r["standards_body"]["status"] == "mismatch"
            for r in results
        ),
        "native_refusal_case_reasons": dict(errors),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("baseline", "native", "source", "git-tree", "rasterizer", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--jobs", type=int, default=4, choices=range(1, 9))
    args = parser.parse_args()
    baseline = args.baseline.read_bytes()
    if digest(baseline) != ROSTER_SHA:
        raise ValueError("Expected the exact sealed v38 4,716-case roster.")
    catalog = json.loads(baseline)
    assert catalog["wpt_revision"] == REVISION
    assert catalog["summary"]["eligible"] == len(catalog["results"]) == 4716
    assert len({r["url"] for r in catalog["results"]}) == 4716
    selected = [
        {**row, "cohort": "canonical_flexbox" if row["test"].startswith(CANONICAL_PREFIX) else "cross_module_flex_path"}
        for row in catalog["results"] if PATH_PATTERN.search(row["test"])
    ]
    assert len(selected) == 608
    assert sum(r["cohort"] == "canonical_flexbox" for r in selected) == 406
    blobs = git_blobs(args.git_tree)
    binary = args.native.read_bytes()
    with TemporaryDirectory(prefix="zig-flex-wpt-binary-") as snapshot:
        native = Path(snapshot) / "zig-styled-browser"
        native.write_bytes(binary)
        native.chmod(0o700)
        worker = partial(execute, native=native, source=args.source.resolve(),
                         rasterizer=args.rasterizer.resolve(), blobs=blobs)
        with ThreadPoolExecutor(max_workers=args.jobs) as workers:
            results = list(workers.map(worker, selected))
    report = {
        "scope": "All flex-purpose test paths in the existing sealed script-free roster; exact native standards-body replay with archived Chromium comparisons. Not the full WPT CSS or flexbox suite.",
        "selection": PATH_PATTERN.pattern,
        "wpt_revision": REVISION,
        "baseline_sha256": ROSTER_SHA,
        "native_sha256": digest(binary),
        "chromium_archived_sha256": catalog["chromium_sha256"],
        "native_profile": PROFILE,
        "separate_from_default_profile": True,
        "sealed_roster_rows": len(catalog["results"]),
        "noncohort_rows_not_rerun_here": len(catalog["results"]) - len(results),
        "cohort_modules": dict(Counter(row["test"].split("/")[1] for row in results)),
        "summary": count(results),
        "by_cohort": {k: count([r for r in results if r["cohort"] == k])
                      for k in ("canonical_flexbox", "cross_module_flex_path")},
        "results": results,
    }
    args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({k: v for k, v in report.items() if k != "results"}, indent=2))


if __name__ == "__main__":
    main()
