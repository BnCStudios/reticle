"""Pinned, script-free WPT render comparisons and independent authored controls."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import re
from tempfile import TemporaryDirectory

HERE=Path(__file__).resolve().parent
P=HERE.parent/"goal-css45/values-reftests.py"
spec=importlib.util.spec_from_file_location("css_value_pairs",P)
h=importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
w=h.wpt
FLAGS=("--certify-static","--standards-body-flow")
SIG=re.compile(rb"\bmargin(?:-top|-bottom)?\s*:\s*(?:[^;{}]{0,80}?[\s,(])?-[0-9.]", re.I)

def raw(rec,source,blobs):
    result=[]
    for side in ("test","reference"):
        f=rec[side]
        b=w.verified_bytes(source/f,blobs[f])
        if blobs[f][1]!=rec[side+"_blob"] or w.safety(b):
            raise ValueError(f"unsafe or changed original: {f}: {w.safety(b)}")
        result.append(b)
    return result

def visible_pair(both):
    return w.pair_status(*both,"==") if not any(isinstance(p,dict) for p in both) else {
        "status":"unsupported","errors":[p for p in both if isinstance(p,dict)]}

def authored(args,server,pages):
    # Distinct colored boxes guard against an empty screenshot counting as a match.
    box='<div id="a"></div><div id="empty"></div><div id="b"></div>'
    base='body{margin:0}#a{width:60px;height:40px;background:green}#b{width:100px;height:12px;background:red}'
    rows=[]
    cases={
        "opposite-signed-adjoining": "#a{margin-bottom:14px}#b{margin-top:-20px}",
        "negative-extrema-through-empty": "#a{margin-bottom:-3px}#empty{margin-top:15px;margin-bottom:-21px}#b{margin-top:4px}",
        "all-negative-adjoining": "#a{margin-bottom:-8px}#empty{margin-top:-12px;margin-bottom:-5px}#b{margin-top:-6px}",
        "body-merge-retains-extrema": "body{margin-top:31px}#a{margin-top:-7px}#b{margin-bottom:-4px}",
        "padding-breaks-adjacency": "body{padding-top:16px}#a{margin-top:8px;margin-bottom:14px}#b{margin-top:-7px}",
        "no-margin-control": "",
    }
    with TemporaryDirectory(prefix="signed-css-controls-") as name:
        t=Path(name)
        for label,css in cases.items():
            content=(f"<!doctype html><html><head><style>{base}{css}</style></head><body>{box}</body></html>").encode()
            route=f"/authored-{label}.html"
            pages[route]=content
            chrome=w.chrome_pixels(args.chromium,f"http://127.0.0.1:{server.server_port}"+route,t,label)
            native=w.zig_pixels(args.native,args.rasterizer,content,t,label,native_args=FLAGS)
            before=w.zig_pixels(args.prior,args.rasterizer,content,t,label+"-before",native_args=FLAGS)
            rows.append({"id":label,"current":visible_pair([chrome,native]),"prior":visible_pair([chrome,before])})
    return rows

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("git-tree","source","inventory","native","prior","chromium","rasterizer","output"):
        p.add_argument("--"+k,type=Path,required=True)
    a=p.parse_args()
    for k in ("native","prior","chromium","rasterizer"): setattr(a,k,getattr(a,k).resolve(strict=True))
    chrome=sha256(a.chromium.read_bytes()).hexdigest()
    if chrome!=h.CHROME_SHA:raise ValueError("wrong Chromium")
    blobs=w.git_blobs(a.git_tree)
    inv=h.pin(a.inventory,blobs)
    before=json.loads((HERE.parent/"goal-css49/release-css-progress.json").read_bytes())
    standing=set(before["verified_urls"])
    assert len(standing)==608 and before["chromium_sha256"]==chrome and before["revision"]==w.REVISION
    legacy=json.loads((HERE.parent/"goal-css45/css-progress-v46.json").read_bytes())
    assert len(legacy["verified_final_urls"])==191
    candidates=[]
    for rec in inv["eligible"]:
        if rec["url"] in standing:continue
        parts=raw(rec,a.source,blobs)
        if any(SIG.search(b) for b in parts):candidates.append(rec)
    server,worker,pages=w.serve()
    try:
        controls=authored(a,server,pages)
        print("Author controls",[(r["id"],r["prior"]["status"],r["current"]["status"]) for r in controls],flush=True)
        def test(rec):
            r=h.attempt(rec,a.source,blobs,a.chromium,a.native,a.rasterizer,server,pages,FLAGS,{},True,True)
            return r
        with ThreadPoolExecutor(max_workers=3) as pool:
            rows=list(pool.map(test,candidates))
        h.persistent_reference(rows,a.source,blobs,a.chromium,server,pages)
        new=[r["url"] for r in rows if r["paired"]=="both_match_upstream_relationship"]
        w.css_references_network=h.safe_css_comments
        def retain(url):
            rec=legacy["proof_by_url"][url]
            final={tuple(q["profile"]) for q in rec["attempts"] if not q["historical"] and q["native_sha256"]==legacy["native_sha256"]}
            assert final
            reasons=[]
            for profile in sorted(final):
                images=[h.native_snapshot(a.native,a.rasterizer,b,profile) for b in raw(rec,a.source,blobs)]
                cmp=({"status":"unsupported","sides":[p for p in images if isinstance(p,dict)]} if any(isinstance(p,dict) for p in images)
                     else w.pair_status(*images,rec["operator"]))
                if cmp["status"]=="pass": return {"url":url,"profile":profile,"result":cmp}
                reasons.append(cmp)
            return {"url":url,"result":{"status":"lost","reasons":reasons}}
        with ThreadPoolExecutor(max_workers=3) as pool:
            retention=list(pool.map(retain,legacy["verified_final_urls"]))
        lost=[r["url"] for r in retention if r["result"]["status"]!="pass"]
    finally:
        server.shutdown();server.server_close();worker.join()
    out=dict(revision=w.REVISION,chromium_sha256=chrome,native_sha256=sha256(a.native.read_bytes()).hexdigest(),
             denominator=40514,candidates=len(candidates),new_ids=new,retained=len(retention)-len(lost),lost=lost,
             authored_controls=controls,status=dict(Counter(r["zig"]["status"] for r in rows)),
             results=rows,retention=retention)
    a.output.write_text(json.dumps(out,indent=2)+"\n")
    print({"new":new,"retained":out["retained"],"lost":lost,"cohort":out["status"]})
    return int(bool(lost) or any(r["current"]["status"]!="pass" for r in controls))

if __name__=="__main__":raise SystemExit(main())
