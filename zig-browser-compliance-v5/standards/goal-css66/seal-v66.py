"""Seal the exact v65 retention and complete, unchanged layer variants."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import subprocess

PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
PRIOR = "4d4aefd1f5ef61291ca89d882aa2cf36177e2d8a122aa8c132d5104e88970cda"
V64 = "cf995aa75b62611ffacd2dd6498955c6e3a375123b7a58525eaaceb7a356a6d7"
FULL = 40514
LAYER = {
    "/css/css-cascade/layer-important.html": (9, 18),
    "/css/css-cascade/layer-vs-inline-style.html": (4, 8),
    "/css/css-cascade/layers-basic.html": (1, 3),
}
BASE_LANES = {"render": 1668, "specified": 574, "computed": 189, "color": 27, "physical": 1}

def digest(data):
    return hashlib.sha256(data).hexdigest()

def load(path):
    raw = path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix == ".gz" else raw)

def sha(path):
    return digest(path.read_bytes())

def source(repo, path):
    return subprocess.check_output(["git", "-C", str(repo), "show", PIN + ":" + path])

def blob(raw):
    return hashlib.sha1(f"blob {len(raw)}\0".encode() + raw).hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("base", "retention", "suite", "renderer", "layer-probe", "wpt", "wpt-source", "inventory", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    a = parser.parse_args()
    previous = load(a.base)
    assert sha(a.base) == PRIOR and previous["revision"] == PIN and previous["denominator"] == FULL
    old_ids = set(previous["verified_urls"])
    assert len(old_ids) == previous["verified"] == 2464
    assert sha(a.inventory) == previous["inventory_sha256"]
    report_paths = {
        "v65-ledger": a.base,
        "v64-retention-gate": a.retention / "verified-retention.json",
        "render-retention": a.retention / "render-retention.json.gz",
        "cssom-retention": a.retention / "cssom-retention.json.gz",
        "physical-retention": a.retention / "physical-retention.json",
        "case-transform-retention": a.suite / "case-transform-retention.json.gz",
        "layers-cssom": a.suite / "layer-wpt.json",
    }
    proof = {key: sha(path) for key, path in report_paths.items()}
    gate = load(report_paths["v64-retention-gate"])
    assert gate["revision"] == PIN and gate["denominator"] == FULL
    assert gate["retained"] == 2459 and gate["retention_by_lane"] == BASE_LANES
    assert gate["proof_sha256"] == {"ledger": V64, **{
        kind: proof[kind + "-retention"] for kind in ("render", "cssom", "physical")
    }}

    render = load(report_paths["render-retention"])
    assert render["native_sha256"] == sha(a.renderer)
    retained = {r["url"] for r in render["results"] if r["retained"]}
    cssom = load(report_paths["cssom-retention"])
    assert len(retained) == BASE_LANES["render"]
    for kind in ("specified", "computed", "color"):
        lane = cssom[kind]
        assert lane["native_sha256"] == sha(a.retention / "probes" / kind)
        ids = {r["id"] for r in lane["results"] if r["passed"]}
        assert not ids & retained and len(ids) == BASE_LANES[kind]
        retained.update(ids)
    physical = load(report_paths["physical-retention"])
    assert physical["candidate_sha256"] == sha(a.retention / "probes/physical")
    assert physical["verified_ids"] == ["/css/css-values/absolute-length-units-001.html"]
    retained.update(physical["verified_ids"])
    assert len(retained) == 2459

    case = load(report_paths["case-transform-retention"])
    assert case["revision"] == PIN and case["denominator"] == FULL
    assert case["native_sha256"] == sha(a.renderer) and case["chromium_sha256"] == previous["chromium_sha256"]
    assert case["inventory_sha256"] == previous["inventory_sha256"]
    assert set(case["new_verified_ids"]) == old_ids - retained
    for row in case["results"]:
        for side in ("test", "reference"):
            raw = (a.wpt_source / row[side]).read_bytes()
            entry = subprocess.check_output(["git", "-C", str(a.wpt), "ls-tree", PIN, "--", row[side]])
            assert entry.split()[2].decode() == row[side + "_blob"]
            assert digest(raw) == row[side + "_sha256"] and blob(raw) == row[side + "_blob"]
        assert row["native"]["status"] == row["chromium"]["status"] == "pass"
    assert len(case["results"]) == len(set(case["new_verified_ids"])) == 5
    assert retained | set(case["new_verified_ids"]) == old_ids

    new = load(report_paths["layers-cssom"])
    assert new["revision"] == PIN and new["chromium_sha256"] == previous["chromium_sha256"]
    assert new["native_sha256"] == sha(a.layer_probe)
    assert set(new["verified_ids"]) == set(LAYER) and not set(LAYER) & old_ids
    inv = load(a.inventory)
    files = {r["path"]: r for r in inv["files"]}
    for url, (count, observations) in LAYER.items():
        row = new["results"][url[1:]]
        raw = source(a.wpt, url[1:])
        assert files[url[1:]]["type"] == "testharness"
        assert row["git_blob"] == blob(raw) and row["source_sha256"] == digest(raw)
        assert set(row["requested"]) == {url[1:]} | new["approved_resource_git_blobs"].keys()
        assert row["chromium"]["status"] == 0 and len(row["chromium"]["tests"]) == count
        assert all(x["status"] == 0 for x in row["chromium"]["tests"])
        assert row["all_matching"] and row["native_assertion_count"] == sum(len(o["expected"]) for o in row["native_rows"]) == observations
        assert all(x["match"] and all(x["result"].get(k) == v for k, v in x["expected"].items()) for x in row["native_rows"])
    for path, sha1 in new["approved_resource_git_blobs"].items():
        assert blob(source(a.wpt, path)) == sha1
    report = {
        "revision": PIN, "denominator": FULL, "inventory_sha256": sha(a.inventory),
        "chromium_sha256": previous["chromium_sha256"], "integrated_renderer_sha256": sha(a.renderer),
        "layer_probe_sha256": sha(a.layer_probe), "previous": len(old_ids), "retention_replayed": len(old_ids),
        "retention_by_lane": {**BASE_LANES, "render": BASE_LANES["render"] + 5},
        "verified": len(old_ids) + len(LAYER), "pct": 100 * (len(old_ids) + len(LAYER)) / FULL,
        "added": len(LAYER), "added_by_lane": {"cssom-author-layer": sorted(LAYER)},
        "verified_urls": sorted(old_ids | LAYER.keys()), "proof_sha256": proof,
    }
    a.output.write_text(json.dumps(report, indent=2) + "\n")

if __name__ == "__main__":
    main()
