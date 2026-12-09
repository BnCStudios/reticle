"""Verify the checkpoint's whole-file JavaScript union on one exact native binary."""
import argparse
from collections import defaultdict
from hashlib import sha256
import json
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
BASE = HERE.parent
sys.path.insert(0, str(BASE))
from wide_js import PIN, all_blobs, inventory

CHROMIUM = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"

def read(p):
    return json.loads(p.read_bytes())

def hash_file(p):
    return sha256(p.read_bytes()).hexdigest()

def prior_ids():
    previous = read(BASE / "goal-v41/test262-union.json")
    ids = set().union(*(set(x) for x in previous["segments"].values()))
    for progress in [f"goal-v{n}/test262-progress.json" for n in range(42, 46)] + ["goal-v47/combined-progress.json"]:
        for row in read(BASE / progress)["lanes"]:
            ids.update(row["files"])
    for name in ("formals-wide-final", "classes-ordinary-stage"):
        ids.update(read(BASE / f"goal-v47/{name}.json")["new_ids"])
    assert len(ids) == 5018
    return ids

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("repo", "native", "retention", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    p.add_argument("--exclude-all-harness", action="store_true")
    p.add_argument("reports", nargs="+", type=Path)
    a = p.parse_args()
    native = hash_file(a.native)
    prev = prior_ids()
    retention = read(a.retention)
    assert retention["verified"] == retention["prior_files"] == len(prev)
    assert retention["pin"] == PIN and retention["native_sha256"] == native
    assert retention["chromium_sha256"] == CHROMIUM and not (retention["lost"] or retention["gaps"])
    reports = {p.name: (p, read(p)) for p in a.reports}
    assert len(reports) == len(a.reports)
    keys = set().union(*(d["verified_ids"] for _, d in reports.values()))
    tracked = dict(inventory(a.repo))
    assert len(tracked) == 54126
    exact = {p: (b, sha256(raw).hexdigest()) for p,b,raw in all_blobs(a.repo, [(p, tracked[p]) for p in sorted(keys)])}
    excluded_prior = {path for path in prev if path.startswith("test/harness/")} if a.exclude_all_harness else set()
    ids = prev - excluded_prior
    scored_baseline = len(ids)
    lanes = {}
    adapter_self_tests = set(excluded_prior)
    for report, d in reports.values():
        assert d["pin"] == PIN and d["native_sha256"] == native
        assert d["browser"]["sha256"] == CHROMIUM and d["standalone"] == 53832
        group = defaultdict(list)
        for row in d["results"]:
            group[row["path"]].append(row)
        lane = set(d["verified_ids"])
        assert len(lane) == d["verified_all_required_modes"]
        for path in lane:
            meta = d["admitted_details"][path]
            assert (meta["blob"], meta["sha256"]) == exact[path]
            assert sorted(r["mode"] for r in group[path]) == sorted(meta["modes"])
            for row in group[path]:
                observed, reference = row["zig_observed"], row["chromium_observed"]
                assert row["zig"] == row["chromium"] == "match"
                assert reference["error"] is None and observed["error_name"] is None
                assert observed["assertions"] == reference["assertions"] and observed["assertions"] > 0
                assert not observed["assertion_failed"] and not reference["assertion_failed"]
        adapters = {path for path in lane if path.startswith("test/harness/")}
        adapter_self_tests |= adapters
        added = lane - adapters - ids
        ids.update(added)
        lanes[report.name] = dict(report_sha256=hash_file(report), complete=len(lane), added=len(added), added_ids=sorted(added))
    result = dict(pin=PIN, chromium_sha256=CHROMIUM, native_sha256=native, standalone=53832,
                  previous_on_binary=len(prev), scored_baseline=scored_baseline, net_additions=len(ids)-scored_baseline,
                  verified=len(ids), percent=len(ids)/538.32,
                  target=5384, met=len(ids)>=5384, remaining=max(0,5384-len(ids)),
                  excluded_harness_self_tests=sorted(adapter_self_tests), inclusive_harness_score=len(ids)+len(adapter_self_tests), lanes=lanes,
                  retention_sha256=hash_file(a.retention))
    a.output.write_text(json.dumps(result, indent=2) + "\n")
    print({k: v for k, v in result.items() if k != "lanes"}, {k: v["added"] for k, v in lanes.items()})

if __name__ == "__main__":
    main()
