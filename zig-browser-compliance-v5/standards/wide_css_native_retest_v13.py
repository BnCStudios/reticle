"""Fast CSS-only regression replay against the sealed checkpoint 12 Chromium evidence."""
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import json
import xml.etree.ElementTree as ET
import subprocess

from wide_css import git_blobs, verified_bytes, safety, zig_pixels, pair_status

BASELINE_SHA256 = "a7dab31a0190608027a72b88a59a54ad110f33166077773df7fee811eb12684b"


def run(case, source, blobs, zig, raster):
    with TemporaryDirectory() as td:
        readings = {}
        for side in ("test", "reference"):
            content = verified_bytes(source / case[side], blobs[case[side]])
            if blobs[case[side]][1] != case[side + "_blob"] or safety(content):
                raise ValueError("Unsafe or changed pinned fixture")
            try:
                readings[side] = zig_pixels(zig, raster, content, Path(td), side)
            except (OSError, ValueError, KeyError, ET.ParseError, subprocess.SubprocessError) as err:
                readings[side] = {"status": "error", "error": type(err).__name__}
        unavailable = {k: v for k, v in readings.items() if isinstance(v, dict)}
        if unavailable:
            status = "error" if any(x["status"] == "error" for x in unavailable.values()) else "unsupported"
            outcome = {"status": status, "details": unavailable}
        else:
            outcome = pair_status(readings["test"], readings["reference"], case["operator"])
    return {
        **case,
        "before_zig": case["zig"],
        "zig": outcome,
        "paired": (
            "both_match_upstream_relationship"
            if outcome["status"] == case["chromium"]["status"] == "pass"
            else "native_mismatch"
            if outcome["status"] == "mismatch" and case["chromium"]["status"] == "pass"
            else "unscored"
        ),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "git-tree", "baseline", "zig", "svg-rasterizer", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    baseline_bytes = args.baseline.read_bytes()
    if sha256(baseline_bytes).hexdigest() != BASELINE_SHA256:
        parser.error("Checkpoint 12 report hash does not match")
    baseline = json.loads(baseline_bytes)
    blobs = git_blobs(args.git_tree.resolve(strict=True))
    with ThreadPoolExecutor(max_workers=4) as pool:
        rows = list(pool.map(lambda case: run(case, args.source, blobs, args.zig.resolve(strict=True),
                                             args.svg_rasterizer.resolve(strict=True)), baseline["results"]))
    counts = {k: dict(Counter((row[k]["status"] if k in ("zig", "before_zig") else row[k]) for row in rows))
              for k in ("zig", "before_zig", "paired")}
    args.output.write_text(json.dumps({
        "scope": "Fresh native rasterization on all 157 original cases. Pair scores use unchanged Chromium evidence from checkpoint 12; not a new Chromium run.",
        "source_report_sha256": BASELINE_SHA256,
        "revision": baseline["revision"], "counts": counts, "results": rows,
    }, indent=2, sort_keys=True) + "\n")
    print(counts)
