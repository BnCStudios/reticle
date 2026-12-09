"""Replay the complete credited CSSOM roster, using exact fixture bytes and no reclassification."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
import gzip
from hashlib import sha256
import importlib.util
import json
import os
import sys
from pathlib import Path

D = Path(os.environ.get("CSSOM_STANDARDS_ROOT", Path(__file__).resolve().parent.parent)).resolve()

def read(path):
    raw = path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix == ".gz" else raw)

spec = importlib.util.spec_from_file_location("cssom_v53", D / "goal-css53/replay-cssom.py")
adapter = importlib.util.module_from_spec(spec)
spec.loader.exec_module(adapter)

def roster(kind):
    v54 = read(D / f"goal-css54/{kind}.json.gz")
    v55 = read(D / f"goal-css55/{kind}.json.gz")
    v56 = read(D / f"goal-css56/cssom-{kind}.json.gz")
    v57 = read(D / f"goal-css57/cssom-{kind}.json.gz")
    v58 = read(D / f"goal-css58/cssom-{kind}.json.gz")
    v59 = read(D / f"goal-css59/cssom-{kind}.json.gz")
    prior_filter = Path(os.environ["V60_FILTER_PROOF_ROOT"])
    v60 = read(prior_filter / f"{kind}-filters.json.gz")
    ledger = read(D / "goal-css60/release-css-progress.json")
    wanted = set(v55["retained_ids"]) | set(v55["new_verified_ids"]) | set(v56["new_verified_ids"]) | set(v57["new_verified_ids"]) | set(v58["new_verified_ids"]) | set(v59["new_verified_ids"])
    assert wanted <= set(ledger["verified_urls"])
    wanted.update(v60["new_verified_ids"])
    assert wanted <= set(ledger["verified_urls"])
    assert len(wanted) == {"specified": 558, "computed": 183}[kind]
    rows, _ = adapter.prep(kind)
    by_id = {r["id"]: r for r in rows}
    for report in (v54, v55, v56, v57, v58, v59, v60):
        assert report["kind"] == kind and report["revision"] == adapter.specmod.REVISION
        assert report["chromium_sha256"] == adapter.specmod.CHROME
        for row in report["results"]:
            if row["id"] in report["new_verified_ids"]:
                assert row.get("live_complete", row.get("native_complete")) and row["fresh_chromium"]["status"] == "match"
                by_id[row["id"]] = {"properties": sorted({c["property"] for c in row["calls"]}), **row}
    return [by_id[id] for id in sorted(wanted)]

def replay(kind, binary, workers):
    digest = sha256(binary.read_bytes()).hexdigest()
    @lru_cache(maxsize=65536)
    def specified(prop, value):
        return adapter.specmod.native_query(binary, (prop, value))
    def run(row):
        if kind == "specified":
            adapter.verified(row)
            results = [adapter.specmod.assess(call, specified(call["property"], call["value"]))
                       for call in row["calls"]]
            passed = all(x == "pass" for x in results)
        else:
            observed = adapter.query_row(kind, binary, row)
            results, passed = observed["live_status"], observed["live_complete"]
        return {"id": row["id"], "passed": passed, "results": results}
    with ThreadPoolExecutor(max_workers=workers) as pool:
        results = list(pool.map(run, roster(kind)))
    assert sha256(binary.read_bytes()).hexdigest() == digest
    return {"native_sha256": digest, "results": results,
            "retained": sum(row["passed"] for row in results),
            "lost": [row["id"] for row in results if not row["passed"]]}

def replay_color(binary, already_credited, workers, source, wpt_git, inventory):
    spec = importlib.util.spec_from_file_location("css_color_original",
        D / "goal-css48/color-cssom-context-replay.py")
    color = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(color)
    color.s.SOURCE, color.s.TREE, color.s.INV = source, wpt_git, inventory
    sys.path.insert(0, str(source / "tools"))
    import localpaths
    prior = read(D / "goal-css48/release-color.json")
    ledger = set(read(D / "goal-css56/release-css-progress.json")["verified_urls"])
    assert prior["revision"] == color.s.REVISION and prior["chromium_sha256"] == color.s.CHROME
    required = (set(prior["verified_urls"]) & ledger) - already_credited
    assert len(required) == 21
    canonical, _ = color.candidates()
    found = {r["id"]: r for r in prior["results"] if r["id"] in required}
    rows = {r["id"]: r for r in canonical if r["id"] in required}
    assert set(found) == set(rows) == required
    # The v57 color lane ran complete original tables through a wider
    # live projector. Use that same reviewed extraction and observation,
    # independently of the historical v48 context lane.
    wide_spec = importlib.util.spec_from_file_location("color_v57_original", D / "goal-css57/color-replay.py")
    wide = importlib.util.module_from_spec(wide_spec)
    wide_spec.loader.exec_module(wide)
    wide.s.SOURCE, wide.s.TREE, wide.s.INV = source, wpt_git, inventory
    v57 = read(D / "goal-css57/color-cssom-final.json.gz")
    sealed = read(D / "goal-css57/release-css-progress.json")
    added = set(sealed["added_by_lane"]["color-v57"])
    assert len(added) == 6 and not (added & (required | already_credited))
    assert added <= set(v57["verified_urls"]) & set(sealed["verified_urls"])
    assert v57["revision"] == wide.s.REVISION and v57["chromium_sha256"] == wide.s.CHROME
    wide_rows = {row["id"]:row for row in wide.candidates()[0] if row["id"] in added}
    wide_found = {row["id"]:row for row in v57["results"] if row["id"] in added}
    assert set(wide_rows) == set(wide_found) == added
    digest = sha256(binary.read_bytes()).hexdigest()
    def run(id):
        row = rows[id]
        witness = found[id]
        assert witness["paired"] and all(witness[k] == v for k, v in row.items())
        assert witness["chromium"]["complete_names"] and witness["chromium"]["all_requests_expected"]
        assert witness["chromium"]["harness_status"] == 0 and all(t["status"] == 0 for t in witness["chromium"]["tests"])
        results = [color.assess(call, color.observe(binary, call, row["context"])) for call in row["calls"]]
        return {"id": id, "passed": all(r == "pass" for r in results), "results": results}
    def run_wide(id):
        row = wide_rows[id]
        witness = wide_found[id]
        assert witness["paired"] and all(witness[k] == v for k,v in row.items())
        assert witness["chromium"]["complete_names"] and witness["chromium"]["all_requests_expected"]
        assert witness["chromium"]["harness_status"] == 0 and all(t["status"] == 0 for t in witness["chromium"]["tests"])
        results = [wide.assess(call, wide.observe(binary, call, row["context"])) for call in row["calls"]]
        return {"id": id, "passed": all(r == "pass" for r in results), "results": results}
    with ThreadPoolExecutor(max_workers=workers) as pool:
        results = list(pool.map(run, sorted(required))) + list(pool.map(run_wide, sorted(added)))
    assert sha256(binary.read_bytes()).hexdigest() == digest
    return {"native_sha256": digest, "results": results,
            "retained": sum(row["passed"] for row in results),
            "lost": [row["id"] for row in results if not row["passed"]]}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("specified", "computed", "color", "source", "wpt-git", "inventory", "output"):
        parser.add_argument(f"--{flag}", type=Path, required=True)
    parser.add_argument("--workers", type=int, choices=range(1, 9), default=4)
    args = parser.parse_args()
    adapter.specmod.SOURCE = args.source.resolve(strict=True)
    adapter.base.s.SOURCE = adapter.specmod.SOURCE
    out = {kind: replay(kind, getattr(args, kind).resolve(strict=True), args.workers)
           for kind in ("specified", "computed")}
    out["color"] = replay_color(args.color.resolve(strict=True),
                                {r["id"] for lane in out.values() for r in lane["results"]},
                                args.workers, adapter.specmod.SOURCE, args.wpt_git.resolve(strict=True),
                                args.inventory.resolve(strict=True))
    out.update(revision=adapter.specmod.REVISION, denominator=40514,
               chromium_reference_sha256=adapter.specmod.CHROME)
    raw = (json.dumps(out, sort_keys=True) + "\n").encode()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(gzip.compress(raw, mtime=0) if args.output.suffix == ".gz" else raw)
    for kind in ("specified", "computed", "color"):
        print(kind, out[kind]["retained"], "/", len(out[kind]["results"]),
              "lost", out[kind]["lost"], flush=True)
    return int(any(out[kind]["lost"] for kind in ("specified", "computed", "color")))

if __name__ == "__main__":
    raise SystemExit(main())
