"""Whole pinned aspect-ratio reftest cohort and independent full-frame controls."""
import argparse
import collections
import concurrent.futures
import hashlib
import importlib.util
import json
import re
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

ROOT=Path.cwd()
def load_adapter(path):
    spec=importlib.util.spec_from_file_location("exact", path)
    h=importlib.util.module_from_spec(spec); spec.loader.exec_module(h)
    return h

def page(css, dom='<div id="box"></div><div id="after"></div>'):
    return ("<!doctype html><style>body{margin:0}"
        "#box{background:green}#after{width:10px;height:10px;background:purple}"
        +css+"</style>"+dom).encode()

def authored(h, exe):
    normal="--certify-static","--standards-body-flow"
    cases={
        "width_to_height": ("#box{width:120px;aspect-ratio:3 / 2}", "#box{width:120px;height:80px}"),
        "decimal_pair_with_auto": ("#box{width:120px;aspect-ratio:1.5 auto}", "#box{width:120px;height:80px}"),
        "width_clamp": ("#box{width:300px;max-width:120px;aspect-ratio:3/2}", "#box{width:120px;height:80px}"),
        "height_clamp": ("#box{width:120px;max-height:45px;aspect-ratio:3/2}", "#box{width:120px;height:45px}"),
        "opposing_clamps": ("#box{width:120px;max-height:45px;min-height:50px;aspect-ratio:3/2}", "#box{width:120px;height:50px}"),
        "border_box_asymmetric": (
            "#box{width:120px;padding:8px 4px 2px 10px;border:3px solid blue;box-sizing:border-box;aspect-ratio:3/2}",
            "#box{width:120px;height:80px;padding:8px 4px 2px 10px;border:3px solid blue;box-sizing:border-box}"),
        "auto_ratio_uses_content_box": (
            "#box{width:120px;padding:8px 4px 2px 10px;border:3px solid blue;box-sizing:border-box;aspect-ratio:auto 2}",
            "#box{width:120px;height:66px;padding:8px 4px 2px 10px;border:3px solid blue;box-sizing:border-box}"),
        "normal_auto_width_fills_container": (
            "#box{aspect-ratio:4}", "#box{height:200px}"),
        "content_box_asymmetric": (
            "#box{width:120px;padding:8px 4px 2px 10px;border:3px solid blue;aspect-ratio:3/2}",
            "#box{width:120px;height:80px;padding:8px 4px 2px 10px;border:3px solid blue}"),
        "percent_width_basis": ("#box{width:25%;aspect-ratio:2}", "#box{width:200px;height:100px}"),
        "height_definite_is_not_replaced": ("#box{width:120px;height:40px;aspect-ratio:3/2}", "#box{width:120px;height:40px}"),
        "narrow_border_minimum": (
            "#box{width:60px;padding:10px;border:3px solid blue;box-sizing:border-box;aspect-ratio:3/1}",
            "#box{width:60px;height:26px;padding:10px;border:3px solid blue;box-sizing:border-box}"),
        "degenerate_ratio_behaves_as_auto": (
            "#box{width:120px;aspect-ratio:0/2}", "#box{width:120px}"),
        "fractional_choice_clamps_before_precision_check": (
            "#box{width:100px;aspect-ratio:3/1;max-height:20px}", "#box{width:100px;height:20px}"),
    }
    out={}
    original=h.original
    try:
        for name,(test_css,ref_css) in cases.items():
            raw=[page(test_css),page(ref_css)]
            with TemporaryDirectory(prefix="ratio-controls-") as tmp:
                imgs=[h.wpt.zig_pixels(exe,h.m.RASTER,src,Path(tmp),str(i),native_args=normal) for i,src in enumerate(raw)]
            assert not any(isinstance(img,dict) for img in imgs),(name,imgs)
            row={"operator":"==","test":f"ratio-control/{name}.html","reference":f"ratio-control/{name}-ref.html",
                 "test_mime":"text/html","reference_mime":"text/html"}
            h.original=lambda _r,side,_b: raw[side=="reference"]
            h.chromium([row],{})
            out[name]={"native":h.wpt.pair_status(*imgs,"=="),"chromium":row["chromium"]}
        # An empty child with a definite height contributes a real automatic
        # block minimum; the purple sibling proves displacement too.
        tall='<div id="box"><div id="child"></div></div><div id="after"></div>'
        child="#child{height:95px}"
        raw=[page(child+"#box{width:120px;aspect-ratio:3}", tall),
             page(child+"#box{width:120px;height:95px}", tall)]
        with TemporaryDirectory(prefix="ratio-controls-") as tmp:
            imgs=[h.wpt.zig_pixels(exe,h.m.RASTER,src,Path(tmp),str(i),native_args=normal) for i,src in enumerate(raw)]
        assert not any(isinstance(img,dict) for img in imgs),imgs
        row={"operator":"==","test":"ratio-control/minimum.html","reference":"ratio-control/minimum-ref.html",
             "test_mime":"text/html","reference_mime":"text/html"}
        h.original=lambda _r,side,_b: raw[side=="reference"]
        h.chromium([row],{})
        out["measured_content_raises_auto_minimum"]={"native":h.wpt.pair_status(*imgs,"=="),"chromium":row["chromium"]}
        negatives={}
        for name,css in {
            "nonintegral_geometry":"#box{width:100px;aspect-ratio:3/1}",
            "reverse_from_height":"#box{height:100px;aspect-ratio:2}",
            "relative_box":"#box{position:relative;width:100px;aspect-ratio:1}",
            "body_scope":"body{width:100px;aspect-ratio:1}",
            "inline_scope":"#box{display:inline;width:100px;aspect-ratio:1}",
        }.items():
            q=subprocess.run([str(exe),"snapshot","--viewport","800","600",*normal],
                             input=page(css),capture_output=True,timeout=10)
            assert q.returncode!=0 and not q.stdout
            negatives[name]=q.stderr.decode().splitlines()[0]
    finally:
        h.original=original
    return {"outcomes":out,"atomic_refusals":negatives,"counts_toward_wpt":False}

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--baseline",type=Path,required=True)
    ap.add_argument("--candidate",type=Path,required=True)
    ap.add_argument("--output",type=Path,required=True)
    ap.add_argument("--adapter",type=Path,required=True)
    ap.add_argument("--ledger",type=Path,required=True)
    ap.add_argument("--family",action="append",help="Optional original CSS path prefix")
    ap.add_argument("--replay-id",action="append",help="Replay known original variants on the exact merged runtime")
    ap.add_argument("--jobs",type=int,default=2,choices=(1,2))
    ap.add_argument("--no-authored",action="store_true",help="Skip standalone authored controls for independent profiling")
    a=ap.parse_args()
    base=a.baseline.resolve(strict=True)
    new=a.candidate.resolve(strict=True)
    h=load_adapter(a.adapter)
    h.m.SEALED=a.ledger
    chrome=h.m.digest(h.m.CHROME)
    native_hash=h.m.digest(new)
    baseline_hash=h.m.digest(base)
    assert chrome==h.m.helper.CHROME_SHA
    authored_result=authored(h,new) if not a.no_authored else {"outcomes":{},"counts_toward_wpt":False}
    print("Authored controls:",{k:(b["native"]["status"],b["chromium"]["status"]) for k,b in authored_result["outcomes"].items()},flush=True)
    assert all(r["native"]["status"]==r["chromium"]["status"]=="pass" for r in authored_result["outcomes"].values())
    families=a.family or ["css/css-sizing/aspect-ratio/"]
    assert all(f.startswith("css/") and ".." not in f for f in families)
    paths, rows, census, tagged=h.enrollment(families,4096)
    if a.replay_id:
        requested=set(a.replay_id)
        rows=[row for row in rows if row["url"] in requested]
        assert len(rows)==len(requested)
    elif a.family:
        selector=re.compile(rb"(?:^|[;{\s])aspect-ratio\s*:",re.I)
        rows=[row for row in rows if selector.search(h.original(row,"test",paths))]
    ledger=json.loads(a.ledger.read_bytes())
    assert ledger["revision"]==h.wpt.REVISION and ledger["denominator"]==40514
    old=set(ledger["verified_urls"])
    assert len(old)==1264
    rawprofile=h.PROFILE
    fonts=Path("/usr/share/fonts/truetype/noto")
    pins={"NotoSans-Regular.ttf":"89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
          "NotoSans-Bold.ttf":"e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5"}
    for name,pin in pins.items(): assert h.m.digest(fonts/name)==pin
    h.PROFILE=rawprofile+("--font-regular", str(fonts/"NotoSans-Regular.ttf"), "--font-bold", str(fonts/"NotoSans-Bold.ttf"))
    print("Enrolled originals",len(rows),census,flush=True)
    def probe(row):
        r={**row,"recovered_html":True}
        preflight=h.native(new,r,paths,True)
        r["preflight"]=preflight
        if any(value!="admitted" for value in preflight.values()):
            r["outcome"]="candidate_refused"
            return r
        r["baseline_preflight"]=h.native(base,r,paths,True)
        try:
            r["native"]=h.native(new,r,paths,False)
            if all(x=="admitted" for x in r["baseline_preflight"].values()):
                r["baseline_native"]=h.native(base,r,paths,False)
        except (OSError,ValueError,subprocess.SubprocessError) as e:
            r["native"]={"status":"error","error":type(e).__name__}
        r["outcome"]="ready"
        return r
    with concurrent.futures.ThreadPoolExecutor(max_workers=a.jobs) as pool: reports=list(pool.map(probe,rows))
    ready=[r for r in reports if r["outcome"]=="ready"]
    print("Comparing in pinned Chromium",len(ready),flush=True)
    if ready:h.chromium(ready,paths)
    wins=[]; behavior=[]
    for r in ready:
        r["outcome"]="native_"+r["native"]["status"]+":chromium_"+r["chromium"]["status"]
        if r["native"]["status"]==r["chromium"]["status"]=="pass" and r["url"] not in old:
            wins.append(r["url"])
            if r.get("baseline_native",{}).get("status")!="pass":behavior.append(r["url"])
    assert h.m.digest(new)==native_hash and h.m.digest(base)==baseline_hash
    data={"revision":h.wpt.REVISION,"denominator":40514,"inventory_sha256":h.m.helper.PIN,
          "native_sha256":native_hash,"baseline_sha256":baseline_hash,"chromium_sha256":chrome,
          "original_mimes":True,"native_profile":h.PROFILE,"host_font_pins":pins,
          "sample_count":len(reports),"scope_prefixes":families,"replay_subset":bool(a.replay_id),"census":census,"new_verified_ids":sorted(wins),
          "new_behavior_ids":sorted(behavior),"results":reports,"authored":authored_result,
          "dispositions":collections.Counter(r["outcome"] for r in reports)}
    a.output.write_text(json.dumps(data,indent=2,sort_keys=True)+"\n")
    print(data["dispositions"],wins,flush=True)
if __name__=="__main__":main()
