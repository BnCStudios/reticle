"""Rerun native across all measured CSS pairs against pinned archived Chromium reference observations."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from wide_css import REVISION, git_blobs, pair_status, safety, verified_bytes, write_json, zig_pixels
from wide_css_batch_v16 import INVENTORY_SHA, N_SHARDS, seal, shard

PASS="both_match_upstream_relationship"
CHROME_SHA="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
SIDES=("test","reference")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def rerun(a, row, blobs, previously_run=None):
    if previously_run is not None:
        return pair(row, previously_run)
    with TemporaryDirectory(prefix="wpt-css-native-replay-") as tmp:
        bodies=[verified_bytes(a.source/row[side],blobs[row[side]]) for side in SIDES]
        if any(safety(body) for body in bodies):
            raise ValueError("No longer an admitted static fixture")
        shots=[zig_pixels(a.zig,a.svg_rasterizer,body,Path(tmp),side)
               for body,side in zip(bodies,SIDES,strict=True)]
    detail={side:shot for side,shot in zip(SIDES,shots,strict=True) if isinstance(shot,dict)}
    if detail:
        zig={"status":"error" if any(case["status"]=="error" for case in detail.values()) else "unsupported",
             "details":detail}
    else:
        zig=pair_status(*shots,row["operator"])
    return pair(row,zig)


def pair(row,zig):
    chrome=row["chromium"]["status"]
    paired=PASS if chrome==zig["status"]=="pass" else "native_mismatch" if chrome=="pass" and zig["status"]=="mismatch" else "unscored"
    return {**row,"baseline_zig":row["zig"]["status"],"baseline_paired":row["paired"],"zig":zig,"paired":paired}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for opt in ("source","git-tree","inventory","zig","svg-rasterizer","output"):
        p.add_argument("--"+opt,required=True,type=lambda s:Path(s).resolve())
    p.add_argument("--reports",nargs="+",required=True,type=Path)
    p.add_argument("--jobs",type=int,default=4)
    p.add_argument("--all-native",action="store_true",help="Also run remaining exact fixtures without claiming Chromium evidence")
    p.add_argument("--native-run",type=Path,help="Reuse a just-completed native run of this same exact binary to add more Chromium reference shards")
    a=p.parse_args()
    if not 1<=a.jobs<=8:
        p.error("Choose up to eight native workers")
    blobs=git_blobs(a.git_tree)
    catalog={r["url"]:r for r in seal(a.inventory,blobs)}
    reference_ids=set()
    batches={}
    rows=[]
    for file in a.reports:
        r=json.loads(file.read_bytes())
        idx=r["shard"]["index"]
        if (idx in batches or r["revision"]!=REVISION or r["chromium"]["sha256"]!=CHROME_SHA
            or r["shard"]["count"]!=N_SHARDS or r["viewport"]!={"width":800,"height":600,"device_scale":1}
            or r.get("inventory_sha256",INVENTORY_SHA)!=INVENTORY_SHA):
            raise ValueError(f"Input evidence is incompatible: {file.name}")
        expected={k for k in catalog if shard(k)==idx}
        actual={row["url"] for row in r["results"]}
        if actual!=expected or actual & reference_ids or len(actual)!=len(r["results"]):
            raise ValueError("Reference coverage is incomplete or duplicated")
        for row in r["results"]:
            original=catalog[row["url"]]
            if any(row.get(k)!=v for k,v in original.items()):
                raise ValueError("Case bytes changed")
        batches[idx]={"file":file.name,"sha256":sha(file),"cases":len(actual)}
        rows.extend(r["results"])
        reference_ids.update(actual)
    if a.all_native:
        rows.extend({**case,"chromium":{"status":"not_run"},"zig":{"status":"not_run"},"paired":"unscored"}
                    for key,case in catalog.items() if key not in reference_ids)
    prior={}
    if a.native_run:
        run=json.loads(a.native_run.read_bytes())
        if (run["zig_sha256"]!=sha(a.zig) or run["inventory_sha256"]!=INVENTORY_SHA
            or run["wpt_revision"]!=REVISION or len(run["results"])!=len(catalog)):
            raise ValueError("Existing native run must cover the entire sealed catalog and match the binary")
        for r in run["results"]:
            if r["url"] in prior or any(r[k]!=v for k,v in catalog[r["url"]].items()):
                raise ValueError("Native execution roster differs")
            prior[r["url"]]=r["zig"]
    with ThreadPoolExecutor(max_workers=a.jobs) as pool:
        results=list(pool.map(lambda row:rerun(a,row,blobs,prior.get(row["url"])),rows))
    lost=[r["url"] for r in results if r["baseline_paired"]==PASS and r["paired"]!=PASS]
    gained=[r["url"] for r in results if r["baseline_paired"]!=PASS and r["paired"]==PASS]
    errors=Counter()
    for row in results:
        errors.update({v.get("error","unknown") for v in row["zig"].get("details",{}).values()})
    summary={"eligible":len(catalog),"executed_native":len(results),"with_archived_reference":len(reference_ids),
             "without_reference":len(catalog)-len(reference_ids),"not_run_native":len(catalog)-len(results),
             "archived_reference_errors":sum(r["chromium"]["status"]=="error" for r in results),
             "chromium":dict(Counter(r["chromium"]["status"] for r in results)),
             "zig":dict(Counter(r["zig"]["status"] for r in results)),
             "paired":dict(Counter(r["paired"] for r in results)),
             "native_error_case_counts":dict(errors.most_common()),
             "gained_vs_archived":gained,"lost_vs_archived":lost}
    write_json(a.output,{"scope":"Every listed Zig case freshly replayed. Only listed reference shards have Chromium pixel evidence; other cases are native-only and unpaired.",
                         "inventory_sha256":INVENTORY_SHA,"wpt_revision":REVISION,"zig_sha256":sha(a.zig),
                         "chromium_sha256":CHROME_SHA,"reused_native_report_sha256":sha(a.native_run) if a.native_run else None,"archived_source_shards":batches,"summary":summary,"results":results})
    print(json.dumps(summary),flush=True)
    return int(bool(lost) or summary["zig"].get("error",0)>0)

if __name__=="__main__":
    raise SystemExit(main())
