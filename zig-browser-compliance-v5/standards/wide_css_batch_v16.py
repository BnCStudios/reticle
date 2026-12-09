"""Run deterministic CSS shards from the sealed checkpoint-15 WPT enrollment."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

from wide_css import CHROMIUM, HEIGHT, REVISION, WIDTH, git_blobs, run_pair, serve, write_json, zig_pixels

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from chromium_gate import chromium_identity

INVENTORY_SHA = "46753f0c92ffbe58c0420f59cb117b947eb6016cf68b966364a7457b49616737"
N_SHARDS = 32
CASE_KEYS = {"operator", "reference", "reference_blob", "test", "test_blob", "url"}


def shard(url):
    return int(hashlib.sha256(url.encode()).hexdigest(), 16) % N_SHARDS


def seal(path, blobs):
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != INVENTORY_SHA:
        raise ValueError("Enrollment differs from the frozen checkpoint-15 inventory.")
    data = json.loads(raw)
    if (data["revision"] != REVISION or len(blobs) != 58834 or
            len(data["files"]) != len(blobs) or len(data["eligible"]) != 4716):
        raise ValueError("Unexpected dependency pins or inventory counts.")
    if {r["path"]: r["blob"] for r in data["files"]} != {p: item[1] for p, item in blobs.items()}:
        raise ValueError("Source tree differs from sealed inventory.")
    if len({r["url"] for r in data["eligible"]}) != len(data["eligible"]):
        raise ValueError("Ambiguous case IDs.")
    for row in data["eligible"]:
        if set(row) != CASE_KEYS or row["operator"] not in {"==", "!="}:
            raise ValueError("Unexpected case schema.")
        for side in ("test", "reference"):
            if blobs[row[side]][1] != row[side + "_blob"]:
                raise ValueError("Fixture hashes differ from sealed inventory.")
    return data["eligible"]


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("git-tree", "source", "inventory", "chromium", "zig", "svg-rasterizer", "output-directory"):
        p.add_argument("--"+name, type=Path, required=True)
    p.add_argument("--shards", nargs="+", type=int, required=True)
    p.add_argument("--jobs", default=4, type=int)
    p.add_argument("--strict", action="store_true", help="Fail if any selected pair does not match in both engines.")
    a = p.parse_args()
    if (not 1 <= a.jobs <= 8 or len(set(a.shards)) != len(a.shards)
            or not all(0 <= i < N_SHARDS for i in a.shards)):
        p.error("Expected distinct shard indices from 0 to 31 and 1–8 workers.")
    blobs = git_blobs(a.git_tree.resolve(strict=True))
    cases = seal(a.inventory, blobs)
    source = a.source.resolve(strict=True)
    zig, raster = a.zig.resolve(strict=True), a.svg_rasterizer.resolve(strict=True)
    chrome, version, digest = chromium_identity(a.chromium, CHROMIUM)
    with TemporaryDirectory(prefix="wide-css-batch-smoke-") as temp:
        if isinstance(zig_pixels(zig, raster, b"<!doctype html><p>Ink</p>", Path(temp), "smoke"), dict):
            raise ValueError("Expected a working styled Zig snapshot CLI.")
    native_sha = hashlib.sha256(zig.read_bytes()).hexdigest()
    gaps = False
    for i in a.shards:
        output = a.output_directory / f"css-{i:02d}-of-{N_SHARDS}.json"
        if output.exists():
            raise ValueError(f"Refusing to overwrite existing evidence: {output.name}")
        enrolled = [r for r in cases if shard(r["url"]) == i]
        server, worker, pages = serve()
        try:
            with ThreadPoolExecutor(max_workers=a.jobs) as pool:
                rows = list(pool.map(lambda r: run_pair(r, source, blobs, chrome, zig, raster, server, pages), enrolled))
        finally:
            server.shutdown()
            server.server_close()
            worker.join()
        counts = {"selected":len(rows),"eligible":len(cases),
                  "chromium":dict(Counter(r["chromium"]["status"] for r in rows)),
                  "zig":dict(Counter(r["zig"]["status"] for r in rows)),
                  "paired":dict(Counter(r["paired"] for r in rows))}
        gaps |= counts["paired"].get("both_match_upstream_relationship",0) != len(enrolled)
        write_json(output, {
            "schema":1, "revision":REVISION, "inventory_sha256":INVENTORY_SHA,
            "scope":"Exact safe static WPT CSS pairs, within-engine raster relationship.",
            "chromium":{"version":version,"sha256":digest},"native_sha256":native_sha,
            "viewport":{"width":WIDTH,"height":HEIGHT,"device_scale":1},
            "shard":{"count":N_SHARDS,"index":i,"selection":"SHA256 canonical WPT URL mod count"},
            "counts":counts,"results":rows,
        })
        print(json.dumps({"shard":i, **counts}), flush=True)
    return int(a.strict and gaps)


if __name__ == "__main__":
    raise SystemExit(main())
