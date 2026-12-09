#!/usr/bin/env python3
"""Replay every credited v57 render ID through its archived native profile."""
import argparse,functools,gzip,importlib.util,json
from collections import defaultdict,Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory

def read(path):
    data=path.read_bytes()
    return json.loads(gzip.decompress(data) if path.suffix==".gz" else data)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--workspace",type=Path,required=True)
    p.add_argument("--release",type=Path,required=True)
    p.add_argument("--native",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--jobs",type=int,default=3, choices=range(1,9))
    p.add_argument("--batch",action="store_true")
    p.add_argument("--v57-ledger",type=Path,required=True)
    p.add_argument("--v57-wide",type=Path,required=True)
    a=p.parse_args()
    base=a.release/"zig-browser-compliance-v5/standards"
    root=base/"goal-css56"
    spec=importlib.util.spec_from_file_location("census",root/"original-census.py")
    c=importlib.util.module_from_spec(spec);spec.loader.exec_module(c)
    x=c.load_helpers(a.workspace);m=x.m;w=x.wpt
    ledger=read(a.v57_ledger)
    v56=read(root/"release-css-progress.json")
    parent=read(base/"goal-css55/release-css-progress.json")
    assert parent["denominator"]==40514 and parent["verified"]==1320
    assert ledger["revision"]==w.REVISION and ledger["denominator"]==40514 and ledger["verified"]==1910
    blobs=w.git_blobs(m.GIT);inv=m.helper.pin(m.INVENTORY,blobs)
    kind={r["path"]:r["type"] for r in inv["files"]}
    frozen={r["url"]:r for r in inv["eligible"]}
    render={i for i in ledger["verified_urls"] if kind[i[1:]]=="reftest"}
    assert len(render)==1181
    exe=a.native.resolve(strict=True);native_sha=m.digest(exe)
    standard=("--certify-static","--standards-body-flow")
    regular=("--font-regular",x.REGULAR)
    bold=("--font-bold","/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf")
    assert m.digest(Path(regular[-1]))=="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
    assert m.digest(Path(bold[-1]))=="e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5"
    ahem=x.AHEM_FLAGS+bold
    for route,(blob,pin,_) in x.AHEM_PINS.items():assert m.digest(m.SOURCE/route[1:])==pin
    plan=defaultdict(list)
    witness=lambda r: r["status"]=="pass"
    def add(lane,r,flags):
        key=r["url"]
        assert key in render
        assert r["operator"] in {"==","!="}
        assert w.source_path(key)==r["test"]
        pair={s:blobs[r[s]][1] for s in ("test","reference")}
        assert all(pair[s]==r.get(s+"_blob",pair[s]) for s in pair)
        plan[key].append((lane,r,flags))
    def archived(name):
        q=read(base/name)
        assert q["revision"]==w.REVISION and q["denominator"]==40514 and q["chromium_sha256"]==m.helper.CHROME_SHA
        return q
    frozen.update(read(base/"goal-css45/css-progress-v46.json")["proof_by_url"])
    for n in ("goal-css50/translation-integrated.json","goal-css51/inset-integrated.json","goal-css51/radius-integrated.json","goal-css52/layout-exact.json"):
        q=archived(n)
        for r in q["results"]:
            if r["url"] in q["verified_ids"]:frozen[r["url"]]=r
    q=archived("goal-css55/retain-frozen-render.json.gz")
    for old in q["results"]:
        assert old["retained"]
        r=frozen[old["url"]]
        assert [r[s+"_blob"] for s in ("test","reference")]==[old[s+"_blob"] for s in ("test","reference")]
        for att in old["attempts"]:
            if witness(att["result"]):
                flags=tuple(att["profile"])
                add("older-frozen",r,[flags,flags])
    for fn in ["static-v52-discoveries.json","static-exact.json"]:
        q=archived("goal-css53/"+fn)
        for r in q["results"]:
            if r["url"] in q["new_verified_ids"]:
                assert witness(r["chromium"])
                for mode in r["verified_profiles"]:
                    flags=m.PROFILE[mode];assert witness(r["native"][mode])
                    add(fn,r,[flags,flags])
    q=archived("goal-css53/height-exact.json")
    for r in q["results"]:
        if r["url"] in render and r["url"] in q["gained_ids"]:
            assert witness(r["chromium"]) and witness(r["zig"])
            add("height",r,[tuple(q["profile"])]*2)

    for fn,opt,fonts in [
        ("goal-css53/xhtml-css2-final.json.gz","",()),
        ("goal-css53/xhtml-other.json.gz","",()),
        ("goal-css54/static.json.gz","",()),
        ("goal-css54/recovered.json.gz","--recover-static-html",()),
        ("goal-css54/ahem.json.gz","",ahem),
        ("goal-css55/html-ahem.json.gz","--recover-static-html",ahem),
        ("goal-css55/ratio.json.gz","--recover-static-html",regular+bold),
        ("goal-css55/flex.json.gz","--recover-static-html",regular+bold),
    ]:
        q=archived(fn)
        for r in q["results"]:
            if r["url"] in q["new_verified_ids"]:
                assert witness(r["native"]) and witness(r["chromium"])
                args=[standard+(("--static-xhtml",) if r[s+"_mime"]=="application/xhtml+xml" else ((opt,) if opt else ()))+fonts for s in ("test","reference")]
                add(fn,r,args)
    q=read(base/"goal-css54/grid.json.gz")
    assert q["chromium_sha256"]==m.helper.CHROME_SHA
    for r in q["official"]["results"]:
        if r["url"] in q["official"]["new_verified_ids"]:
            assert witness(r["chromium"]) and witness(r["native"])
            add("grid",r,[standard+regular]*2)
    assert len(plan)==679
    for lane in ("grid", "flex", "wrap", "wide"):
        name=f"{lane}-wpt.json.gz"
        proof=root/name
        assert m.digest(proof)==v56["proof_sha256"][name]
        q=read(proof)
        assert q["native_sha256"] == v56["integrated_renderer_sha256"]
        assert q["chromium_sha256"] == m.helper.CHROME_SHA
        q=q["official"] if lane=="grid" else q
        assert q["revision"]==w.REVISION and q["denominator"]==40514
        ids=set(q["new_verified_ids"])
        assert set(v56["added_by_lane"][lane]) <= ids
        for r in q["results"]:
            if r["url"] not in ids:continue
            assert witness(r["native"]) and witness(r["chromium"])
            if lane=="grid":
                args=[standard+regular]*2
            else:
                args=[]
                for side in ("test","reference"):
                    flags=standard+(("--static-xhtml",) if r[side+"_mime"]=="application/xhtml+xml" else ("--recover-static-html",))
                    if lane in ("flex","wrap"):
                        flags+=ahem
                    elif lane=="wide":
                        flags+=x.AHEM_FLAGS if r[side+"_ahem"] else (regular+bold if q["profile_plain_noto"] else ())
                    args.append(flags)
            add("goal-css56/"+name,r,args)
    assert len(plan)==706
    wide=read(a.v57_wide)
    assert m.digest(a.v57_wide)==ledger["proof_sha256"]["wide-original"]
    assert wide["revision"]==w.REVISION and wide["denominator"]==40514
    assert wide["native_sha256"]==ledger["integrated_renderer_sha256"]
    assert wide["chromium_sha256"]==m.helper.CHROME_SHA
    additions=set(ledger["added_by_lane"]["wide-original"])
    assert len(additions)==475 and additions==set(wide["new_verified_ids"])
    assert additions.isdisjoint(plan)
    assert wide["profile_plain_noto"] and not wide.get("profile_ahem_bold",False)
    for r in wide["results"]:
        if r["url"] not in additions:continue
        assert witness(r["native"]) and witness(r["chromium"])
        flags=[]
        for side in ("test","reference"):
            opt="--static-xhtml" if r[side+"_mime"]=="application/xhtml+xml" else "--recover-static-html"
            flags.append(standard+(opt,)+(x.AHEM_FLAGS if r[side+"_ahem"] else regular+bold))
        add("v57-wide-original",r,flags)
    # Capture alpha as well for historical authorized solid-color witnesses.
    spec=importlib.util.spec_from_file_location("rgba_census",Path(__file__).with_name("static-census.py"))
    color=importlib.util.module_from_spec(spec);spec.loader.exec_module(color)
    w.pixels=lambda path:color.rgba_pixels(path,w.WIDTH,w.HEIGHT)
    assert set(plan)==render,(len(plan),sorted(render-set(plan)),sorted(set(plan)-render))
    print(f"Mapped {len(plan)} historical original render IDs each to one or more exact profiles",flush=True)

    @functools.lru_cache(maxsize=64)
    def raster(path, flags, sha):
        raw=w.verified_bytes(m.SOURCE/path,blobs[path])
        if sha:assert m.sha(raw)==sha
        with TemporaryDirectory(prefix="v56-native-retain-") as t:
            return w.zig_pixels(exe,m.RASTER,raw,Path(t),"endpoint",native_args=flags)
    def render_credit(job,pictures=None):
        key,cases=job
        outcomes=[];attempted=set()
        # Any historically proven exact profile remains eligible; no new modes here.
        for lane,r,args in cases:
            token=(r["reference"],r["operator"],*map(tuple,args))
            if token in attempted:continue
            attempted.add(token)
            try:
                lookup=(lambda path,flags,sha:pictures[(path,flags,sha)]) if pictures is not None else raster
                pair=[lookup(r[s],tuple(flags),r.get(s+"_sha256")) for s,flags in zip(("test","reference"),args,strict=True)]
                failure=[y for y in pair if isinstance(y,dict)]
                if failure:
                    proof={"status":"refused","sides":failure}
                elif r.get("native",{}).get("proof")=="four_way_opaque_chromatic_equality":
                    proof=color.raster_relation(w,*pair,r)
                    pinned=r["native"]
                    if (proof["status"]=="solid_chromatic_candidate" and proof["solid_rgba"]==pinned["solid_rgba"]
                        and all(proof[s+"_rgb_sha256"]==pinned[s+"_rgb_sha256"] for s in ("test","reference"))):
                        proof.update(status="pass",mode="historical_four_way_opaque_chromatic_equality")
                else:
                    proof=w.pair_status(*(z[:2] for z in pair),r["operator"])
                    if (lane=="v57-wide-original" and r["operator"]=="!=" and proof["status"]=="pass"
                        and any(proof[s+"_rgb_sha256"]!=r["chromium"][s+"_rgb_sha256"] for s in ("test","reference"))):
                        proof.update(status="mismatch",mode="historical_mismatch_requires_same_endpoint_cross_engine_identity")
            except Exception as e:proof={"status":"error","reason":type(e).__name__}
            info=dict(lane=lane,test_git_blob=blobs[r["test"]][1],reference_git_blob=blobs[r["reference"]][1],reference=r["reference"],operator=r["operator"],native=proof)
            outcomes.append(info)
            if witness(proof):return {"url":key,"retained":True,"attempts":outcomes}
        return {"url":key,"retained":False,"attempts":outcomes}
    grouped=sorted(plan.items(),key=lambda pair:(pair[1][0][1]["reference"],pair[0]))
    if a.batch:
        bs=importlib.util.spec_from_file_location("same_inkscape",root/"batch-raster.py")
        batch=importlib.util.module_from_spec(bs);bs.loader.exec_module(batch)
        cache=a.output.parent
        def bulk(chunk):
            lookup={}
            for _,cases in chunk:
                for _,r,args in cases:
                    for s,flags in zip(("test","reference"),args,strict=True):
                        path=r[s];key=(path,tuple(flags),r.get(s+"_sha256"))
                        if key in lookup:continue
                        raw=w.verified_bytes(m.SOURCE/path,blobs[path]); assert not key[2] or key[2]==m.sha(raw)
                        try:lookup[key]=batch.capture_svg(w,exe,raw,flags)
                        except Exception as e:lookup[key]={"status":"error","reason":type(e).__name__}
            imgs=batch.native_batch(w,m.RASTER,cache,lookup.values())
            result=dict(zip(lookup,imgs,strict=True))
            return [render_credit(job,result) for job in chunk]
        chunks=[grouped[i:i+24] for i in range(0,len(grouped),24)]
        with ThreadPoolExecutor(a.jobs) as pool:
            results=[]
            for n,rows in enumerate(pool.map(bulk,chunks),1):
                results.extend(rows)
                if n%5==0:print(f"Completed {len(results)}/{len(grouped)} render regressions",flush=True)
        results.sort(key=lambda r:r["url"])
    else:
        with ThreadPoolExecutor(a.jobs) as pool: results=sorted(pool.map(render_credit,grouped),key=lambda r:r["url"])
    lost=[r["url"] for r in results if not r["retained"]]
    assert m.digest(exe)==native_sha
    report=dict(revision=w.REVISION,denominator=40514,chromium_sha256=m.helper.CHROME_SHA,native_sha256=native_sha,inkscape_mode="batch-action" if a.batch else "single-export",population=len(render),base_ledger_sha256=m.digest(a.v57_ledger),retained=len(render)-len(lost),lost_ids=lost,results=results)
    a.output.write_bytes(gzip.compress(json.dumps(report,sort_keys=True,separators=(",",":")).encode()+b"\n",mtime=0))
    print(f"Retained {report['retained']}/{len(render)} original render relations; losses: {lost}",flush=True)
    raise SystemExit(bool(lost))

if __name__=="__main__":main()
