#!/usr/bin/env python3
"""Seal fresh CSS WPT wins against exact v57 predecessor and probe/renderer bytes."""
from __future__ import annotations

import argparse
from collections import Counter
import gzip
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import re
import sys

DENOMINATOR = 40514
PREVIOUS = 1910
RENDER_PREVIOUS = 1181
VALUE_PREVIOUS = {"specified": 538, "computed": 163, "color": 27}
PHYSICAL = "/css/css-values/absolute-length-units-001.html"
NAME = re.compile(r"^[a-z][a-z0-9_-]{0,40}$")


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def read(path):
    raw = path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix == ".gz" else raw)


def ensure(condition, message):
    if not condition:
        raise ValueError(message)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("workspace", "release", "renderer", "specified", "computed", "color",
                 "physical-probe", "previous-ledger", "render-retention", "cssom-retention", "physical-retention", "output"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--render", nargs=2, action="append", default=[], metavar=("LANE", "PROOF"))
    parser.add_argument("--cssom", nargs=3, action="append", default=[], metavar=("LANE", "KIND", "PROOF"))
    a = parser.parse_args()

    retained_release = a.release / "zig-browser-compliance-v5/standards"
    retained_ledger = a.previous_ledger
    base = read(retained_ledger)
    previous = set(base["verified_urls"])
    ensure(base["verified"] == len(previous) == PREVIOUS and base["denominator"] == DENOMINATOR, "not exact v57 ledger")
    loader = importlib.util.spec_from_file_location("census", retained_release / "goal-css56/original-census.py")
    module = importlib.util.module_from_spec(loader)
    loader.loader.exec_module(module)
    x = module.load_helpers(a.workspace)
    w, m = x.wpt, x.m
    ref, revision = base["chromium_sha256"], base["revision"]
    ensure(ref == m.helper.CHROME_SHA and digest(m.CHROME) == ref and revision == w.REVISION, "not pinned Chromium/WPT")
    ensure(digest(m.INVENTORY) == base["inventory_sha256"], "inventory drift")
    blobs = w.git_blobs(m.GIT)
    inv = m.helper.pin(m.INVENTORY, blobs)
    kind = {r["path"]: r["type"] for r in inv["files"]}
    sys.path.insert(0, str(m.SOURCE/"tools"))
    import localpaths  # noqa: F401
    from manifest.sourcefile import SourceFile

    binary_flags = {"renderer": a.renderer, "specified": a.specified, "computed": a.computed,
                    "color": a.color, "physical_probe": a.physical_probe}
    binary_pins = {k: digest(p) for k, p in binary_flags.items()}
    proof_pins = {"v57-ledger": digest(retained_ledger)}

    def record(name, path):
        ensure(NAME.fullmatch(name) and name not in proof_pins, f"duplicate or invalid lane: {name}")
        p = Path(path)
        proof_pins[name] = digest(p)
        return read(p)

    def row_pins(row, *, test_type="testharness", test_id=None, test_blob=None, test_sha=None):
        path = w.source_path(test_id)
        ensure(kind.get(path)==test_type, f"unrecognized {test_type} ID: {test_id}")
        if row and "path" in row:
            ensure(row["path"] == path, f"source path mismatch: {test_id}")
        pin = blobs[path]
        raw = w.verified_bytes(m.SOURCE / path, pin)
        ensure(pin[1] == test_blob and sha256(raw).hexdigest() == test_sha, f"source digest mismatch: {test_id}")
        ty, entries = SourceFile(str(m.SOURCE), path, "/", hash=pin[1], contents=raw).manifest_items()
        official = [entry for entry in entries if entry.url == test_id]
        ensure(ty == test_type and len(official) == 1, f"not an original variant: {test_id}")
        return official[0]

    def metadata(q, name):
        ensure(q.get("revision", q.get("wpt_revision")) == revision and q.get("denominator", q.get("population")) == DENOMINATOR, f"wrong WPT pin/scope: {name}")
        ensure(q.get("chromium_sha256", q.get("chromium_reference_sha256", q.get("fresh_chromium_sha256")))==ref, f"wrong Chromium pin: {name}")
        ensure(q.get("inventory_sha256", base["inventory_sha256"])==base["inventory_sha256"], f"wrong inventory pin: {name}")

    render_ids = {v for v in previous if kind.get(w.source_path(v)) == "reftest"}
    render = record("render-retention", a.render_retention)
    metadata(render, "render-retention")
    ensure(render["native_sha256"] == binary_pins["renderer"], "retention renderer differs from final")
    ensure(render["base_ledger_sha256"] == proof_pins["v57-ledger"], "render retention used another base")
    rows = render["results"]
    observed = {r["url"] for r in rows if r["retained"] and any(p["native"]["status"]=="pass" for p in r["attempts"])}
    ensure(len(observed) == len(rows) == RENDER_PREVIOUS == render["retained"] and observed == render_ids and not render["lost_ids"], "old rendered CSS relation missing")
    retained = observed

    values = record("cssom-retention", a.cssom_retention)
    metadata(values, "cssom-retention")
    for name, total in VALUE_PREVIOUS.items():
        block = values[name]
        ensure(block["native_sha256"] == binary_pins[name], f"stale {name} retention probe")
        rows = block["results"]
        ids = {r["id"] for r in rows if r["passed"]}
        ensure(len(ids) == len(rows) == total == block["retained"] and not block["lost"], f"lost old {name} assertion")
        ensure(not ids & retained, f"overlapping/misclassified historical {name} coverage")
        ensure(all(kind.get(w.source_path(i)) == "testharness" for i in ids), f"not pinned {name} testharness IDs")
        retained |= ids

    physical = record("physical-retention", a.physical_retention)
    metadata(physical, "physical-retention")
    ensure(physical["candidate_sha256"] == binary_pins["physical_probe"], "stale physical units probe")
    ensure(physical["verified_ids"] == [PHYSICAL] and physical["url"] == PHYSICAL and PHYSICAL not in retained, "physical units predecessor missing or duplicated")
    row_pins(None, test_id=PHYSICAL, test_blob=physical["original_git_blob"], test_sha=physical["original_sha256"])
    chrome = physical["chromium"]
    new = physical["new_native"]
    ensure(chrome["status"]=="match" and chrome["harness_status"]==0 and chrome["complete_names"] and chrome["all_requests_expected"], "physical reference not verified")
    ensure(new["status"]=="pass" and new["complete"] and len(new["observations"])==len(chrome["tests"])==7, "physical units observations incomplete")
    ensure({t["name"] for t in chrome["tests"] if t["status"]==0}==new["observations"].keys(), "physical assertion identities don't match")
    retained.add(PHYSICAL)
    ensure(retained == previous, "historical ledger identities changed")

    proofs = {}
    for lane, path in a.render:
        report = record(lane, path)
        q = report.get("official", report)
        metadata({**report, **q}, lane)
        ensure(report["native_sha256"] == binary_pins["renderer"], f"stale final renderer in {lane}")
        accepted = set(q["new_verified_ids"])
        ensure(len(accepted) == len(q["new_verified_ids"]), f"duplicate IDs within {lane}")
        rows = {r["url"]: r for r in q["results"] if r["url"] in accepted}
        ensure(len(rows)==len(accepted), f"missing original pair proof in {lane}")
        for id, r in rows.items():
            ensure(r["test"] == w.source_path(id), f"test URL/path mismatch: {id}")
            ensure(r["operator"] in {"==", "!="}, f"unknown relation: {id}")
            ensure(r["native"]["status"]==r["chromium"]["status"]=="pass", f"engines did not agree with upstream: {id}")
            for side in ("native","chromium"):
                v = r[side]
                ensure((v["different_pixels"]==0) == (r["operator"]=="=="), f"wrong raster relation: {id}")
                ensure(all(re.fullmatch(r"[0-9a-f]{64}", v[s+"_rgb_sha256"]) for s in ("test","reference")), f"missing real raster digest: {id}")
            if report.get("strict_ahem_role"):
                ensure(any(r[s+"_ahem"] for s in ("test","reference")), f"strict Ahem case has no original Ahem endpoint: {id}")
                ensure(all(r["native"]["pinned_ahem_outline_by_side"][s] and r["chromium"]["font_requested_by_side"][s]
                      for s in ("test","reference") if r[s+"_ahem"]), f"unproved exact Ahem endpoint role: {id}")
            if any(r[x].get("proof")=="four_way_opaque_chromatic_equality" for x in ("native","chromium")):
                n,c = r["native"],r["chromium"]
                rgba = n.get("solid_rgba")
                ensure(r["operator"]=="==" and not r["metadata"] and len(rgba)==4 and
                       all(type(x) is int and 0<=x<=255 for x in rgba) and rgba[3]==255 and max(rgba[:3])-min(rgba[:3])>=32 and
                       rgba==c.get("solid_rgba"), f"invalid chromatic witness: {id}")
                frozen = sha256(bytes(rgba[:3])*(w.WIDTH*w.HEIGHT)).hexdigest()
                for proof in (n,c):
                    ensure(proof["proof"]=="four_way_opaque_chromatic_equality" and proof["viewport"]==[w.WIDTH,w.HEIGHT]
                           and all(proof[k+"_rgb_sha256"]==frozen for k in ("test","reference")), f"solid viewport proof mismatch: {id}")
            item = row_pins(r, test_type="reftest", test_id=id, test_blob=r["test_blob"], test_sha=r["test_sha256"])
            # This lane only scores one exact relation, never a cherry-picked edge
            # from an untested reference graph.
            refs = list(item.references)
            ensure(len(refs)==1 and w.source_path(refs[0][0])==r["reference"] and refs[0][1]==r["operator"], f"upstream graph mismatch: {id}")
            ensure(kind[r["reference"]]=="support", f"not a leaf support reference: {id}")
            ref_pin = blobs[r["reference"]]
            ref_raw = w.verified_bytes(m.SOURCE/r["reference"], ref_pin)
            ensure(ref_pin[1]==r["reference_blob"] and sha256(ref_raw).hexdigest()==r["reference_sha256"], f"reference digest mismatch: {id}")
            extras = item.to_json()[-1]
            if extras:
                from_census = bool(report.get("catalog_schema"))
                ensure(from_census and set(extras)=={"fuzzy"} and r["operator"]=="==" and len(extras["fuzzy"])==1
                       and extras["fuzzy"][0][0] is None and all(axis[0]==0 and axis[1]>=0 for axis in extras["fuzzy"][0][1]), f"unproven reference metadata: {id}")
        if report.get("requested_exact_ids_sha256"):
            ensure(q.get("total_cases",0)>=len(accepted),f"targeted comparison population is inconsistent: {lane}")
        proofs[lane] = accepted

    for lane, profile, path in a.cssom:
        report = record(lane, path)
        metadata(report, lane)
        ensure(profile in VALUE_PREVIOUS and report["native_sha256"] == binary_pins[profile], f"stale or unknown {lane} / {profile} probe")
        ids = report.get("new_verified_ids", report.get("new_verified_behavior_ids", report.get("verified_urls")))
        accepted = set(ids)
        ensure(len(accepted) == len(ids), f"duplicate IDs within {lane}")
        rows = {r["id"]: r for r in report["results"] if r["id"] in accepted}
        ensure(len(rows)==len(accepted), f"missing assertion proof in {lane}")
        for id, r in rows.items():
            witness = r.get("fresh_chromium", r.get("chromium"))
            ensure(witness["status"]=="match" and witness["harness_status"]==0 and witness["complete_names"] and witness["all_requests_expected"],
                   f"incomplete live Chromium harness: {id}")
            calls = r["calls"]
            ensure(len(calls)>0 and len(calls)==len(witness["tests"]) and all(t["status"]==0 for t in witness["tests"]), f"missing or failed original assertion: {id}")
            ensure(r.get("native_complete") or r.get("live_complete") or r.get("paired"), f"incomplete native harness: {id}")
            row_pins(r, test_id=id, test_blob=r["blob"], test_sha=r["sha256"])
        proofs[lane] = accepted

    seen = set(previous)
    lanes = {}
    overlaps = {}
    for lane, ids in proofs.items():
        overlaps[lane] = sorted(ids & seen)
        lanes[lane] = sorted(ids - seen)
        seen |= ids
    new = seen - previous
    ensure(sum(map(len, lanes.values())) == len(new), "nonunique new credits")
    ensure(all(digest(path)==binary_pins[name] for name,path in binary_flags.items()), "binary mutated during seal")
    target = base["target"]
    result = {
        "revision": revision, "denominator": DENOMINATOR, "inventory_sha256": base["inventory_sha256"],
        "chromium_sha256": ref, "integrated_renderer_sha256": binary_pins["renderer"],
        "native_binaries_sha256": binary_pins,
        "previous": PREVIOUS, "retention_replayed": len(retained),
        "verified": len(seen), "pct": 100*len(seen)/DENOMINATOR, "added": len(new),
        "verified_urls": sorted(seen), "added_by_lane": lanes, "overlapping_lanes": overlaps,
        "target": target, "remaining": max(0,target-len(seen)), "longer_term_target": 4052,
        "retention_by_lane": {"render": RENDER_PREVIOUS, "physical": 1, **VALUE_PREVIOUS},
        "proof_sha256": proof_pins,
    }
    a.output.write_text(json.dumps(result, indent=2)+"\n")
    print(f"{len(seen):,}/{DENOMINATOR:,} = {result['pct']:.4f}% ; +{len(new)}, {len(retained)} retained")
    print(dict(Counter({name:len(ids) for name,ids in lanes.items()})))

if __name__=="__main__":
    main()
