"""Replay unchanged WPT height/constraints cases against the candidate and pinned Chromium."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import re
ROOT = next(p for p in Path(__file__).resolve().parents if (p/"zig-browser-compliance-v5").is_dir())
ST = ROOT/"zig-browser-compliance-v5/standards"
S = importlib.util.spec_from_file_location("v53_height_proof", ST/"goal-css45/values-reftests.py")
V = importlib.util.module_from_spec(S)
S.loader.exec_module(V)
W = V.wpt
SYNTAX = re.compile(rb"(?<![-\w])(?:min-height|max-height)\s*:|(?<![-\w])height\s*:\s*(?:\d+\s*%|auto\b)", re.I)
BASE_SHA = "32227480d554631970b58d873e06620bc0fdbd899186449a46451195d18dd774"
def digest(p):return sha256(p.read_bytes()).hexdigest()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--candidate",type=Path,required=True)
    p.add_argument("--baseline",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--recover-static-html",action="store_true")
    o=p.parse_args()
    base=o.baseline.resolve(strict=True); candidate=o.candidate.resolve(strict=True)
    assert digest(base)==BASE_SHA
    current=digest(candidate)
    profile=("--certify-static", "--standards-body-flow") + (("--recover-static-html",) if o.recover_static_html else ())
    source=ROOT/"wpt-css-corpus-v12"/("wpt-"+W.REVISION)
    pin=ROOT/"wide-conformance-v16/css-inventory-v15.json"
    blobs=W.git_blobs(ROOT/"chromium-reference-local/wpt-official-v7/source")
    inv=V.pin(pin,blobs)
    chrome=next((ROOT/"chromium-reference-local/browsers").rglob("chrome-headless-shell-linux64/chrome-headless-shell"))
    raster=Path("/usr/bin/inkscape");assert digest(chrome)==V.CHROME_SHA
    W.css_references_network=V.safe_css_comments
    rows=[]
    for r in inv["eligible"]:
        raw=W.verified_bytes(source/r["test"],blobs[r["test"]])
        if SYNTAX.search(raw):rows.append(r)
    print(f"Exact inventory height variants: {len(rows)}",flush=True)
    prev=json.loads((ST/"goal-css52/release-css-progress.json").read_bytes())
    assert prev["revision"]==W.REVISION and prev["denominator"]==40514
    old=set(prev["verified_urls"])
    server,worker,pages=W.serve()
    try:
        def replay(x):
            return V.attempt(x,source,blobs,chrome,candidate,raster,server,pages,profile,{},True,True)
        with ThreadPoolExecutor(max_workers=3) as pool:
            scores=list(pool.map(replay,rows))
        V.persistent_reference(scores,source,blobs,chrome,server,pages)
        verdict="both_match_upstream_relationship"
        for r in scores:
            if r["zig"]["status"]==r["chromium"]["status"]=="pass":
                r["paired"]=verdict
                old_out=V.attempt(r,source,blobs,chrome,base,raster,server,pages,profile,{},True,True)
                r["baseline_native"]=old_out["zig"]
        gained=[r["url"] for r in scores if r["paired"]==verdict and r["url"] not in old]
        behavior=[r["url"] for r in scores if r["paired"]==verdict and r["baseline_native"]["status"]!="pass"]
        result=dict(revision=W.REVISION,denominator=40514,baseline_sha256=BASE_SHA,candidate_sha256=current,
                    chromium_sha256=V.CHROME_SHA,inventory_sha256=digest(pin),profile=profile,
                    gained_ids=gained,gained_behavior_ids=behavior,results=scores)
        W.write_json(o.output,result)
        assert digest(candidate)==current
        print({"native":Counter(x["zig"]["status"] for x in scores),"new_verified":gained,"new_behavior":behavior},flush=True)
    finally:
        server.shutdown();server.server_close();worker.join()
if __name__=="__main__":main()
