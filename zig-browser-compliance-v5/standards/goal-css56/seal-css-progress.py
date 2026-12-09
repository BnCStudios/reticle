"""Seal disjoint exact pinned CSS variant wins and require all predecessor IDs."""
import argparse
import gzip
from hashlib import sha256
import json
from pathlib import Path
from urllib.parse import urlsplit

HERE = Path(__file__).resolve().parent
PREV = HERE.parent / "goal-css55/release-css-progress.json"

def digest(p):
    return sha256(p.read_bytes()).hexdigest()

def read(p):
    raw = p.read_bytes()
    return json.loads(gzip.decompress(raw) if p.suffix == ".gz" else raw)

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--inventory", type=Path, required=True)
    p.add_argument("--renderer", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    base = read(PREV)
    ref, revision = base["chromium_sha256"], base["revision"]
    assert base["verified"] == 1320 and base["denominator"] == 40514
    assert digest(args.inventory) == base["inventory_sha256"]
    files = {row["path"]: row["type"] for row in read(args.inventory)["files"]}
    previous = set(base["verified_urls"])
    assert len(previous) == 1320
    executable = digest(args.renderer)
    proof = {}

    def record(name):
        path = HERE / name
        proof[name] = digest(path)
        return read(path)

    def eligible(r, typ):
        path = urlsplit(r).path.removeprefix("/")
        return r.startswith("/css/") and files[path] == typ

    kept_render = record("render-retention.json.gz")
    assert kept_render["native_sha256"] == executable
    assert kept_render["revision"] == revision and kept_render["chromium_sha256"] == ref
    retained = {r["url"] for r in kept_render["results"] if r["retained"]}
    assert len(retained) == 679 and not kept_render["lost_ids"]
    assert retained == {x for x in previous if eligible(x, "reftest")}

    kept_value = record("cssom-retention.json.gz")
    assert kept_value["revision"] == revision and kept_value["chromium_reference_sha256"] == ref
    for lane, count in (("specified", 471), ("computed", 148), ("color", 21)):
        block = kept_value[lane]
        assert not block["lost"] and block["retained"] == len(block["results"]) == count
        ids = {r["id"] for r in block["results"] if r["passed"]}
        assert len(ids) == count and not retained & ids
        retained |= ids
    physical = record("physical-retention.json")
    assert physical["revision"] == revision and physical["chromium_sha256"] == ref
    assert physical["new_native"]["status"] == "pass" and physical["chromium"]["status"] == "match"
    assert physical["verified_ids"] == ["/css/css-values/absolute-length-units-001.html"]
    retained |= set(physical["verified_ids"])
    assert retained == previous

    preferred = set()
    hits = {}
    overlaps = {}
    for lane in ("grid", "flex", "wrap", "wide"):
        r = record(f"{lane}-wpt.json.gz")
        assert r["native_sha256"] == executable and r["chromium_sha256"] == ref
        q = r["official"] if lane == "grid" else r
        assert q["revision"] == revision and q["denominator"] == 40514
        ids = set(q["new_verified_ids"])
        cases = {row["url"]: row for row in q["results"] if row["url"] in ids}
        assert set(cases) == ids
        for id, row in cases.items():
            assert eligible(id, "reftest") and row["native"]["status"] == row["chromium"]["status"] == "pass"
            assert row["operator"] in ("==", "!=")
            assert all(len(row[side + "_blob"]) == 40 and len(row[side + "_sha256"]) == 64
                       for side in ("test", "reference"))
        overlaps[lane] = sorted(ids & (previous | preferred))
        hits[lane] = sorted(ids - previous - preferred)
        preferred |= ids - previous

    for kind in ("specified", "computed"):
        r = record(f"cssom-{kind}.json.gz")
        assert r["revision"] == revision and r["denominator"] == 40514 and r["chromium_sha256"] == ref
        assert r["native_sha256"] == kept_value[kind]["native_sha256"] and not r["lost_prior_ids"]
        added = set(r["new_verified_ids"])
        cases = {row["id"]: row for row in r["results"] if row["id"] in added}
        assert set(cases) == added and not added & (previous | preferred)
        assert all(eligible(id, "testharness") and row["native_complete" if kind == "specified" else "live_complete"] and row["fresh_chromium"]["status"] == "match"
                   for id, row in cases.items())
        preferred |= added
        hits[kind] = sorted(added)

    assert digest(args.renderer) == executable
    all_cases = previous | preferred
    assert sum(map(len, hits.values())) == len(preferred)
    result = {
        "revision": revision, "denominator": base["denominator"], "inventory_sha256": base["inventory_sha256"],
        "chromium_sha256": ref, "integrated_renderer_sha256": executable,
        "previous": len(previous), "retention_replayed": len(retained),
        "verified": len(all_cases), "pct": len(all_cases)*100/base["denominator"], "added": len(preferred),
        "added_by_lane": hits, "overlapping_lanes": overlaps, "verified_urls": sorted(all_cases),
        "target": base["target"], "remaining": max(0, base["target"] - len(all_cases)),
        "proof_sha256": proof,
    }
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps({k:v for k, v in result.items() if k not in ("proof_sha256","added_by_lane","overlapping_lanes","verified_urls")}))
    print({lane: len(ids) for lane, ids in hits.items()})

if __name__ == "__main__":
    main()
