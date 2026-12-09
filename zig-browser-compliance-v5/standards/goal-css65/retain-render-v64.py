#!/usr/bin/env python3
"""Replay 1,633 v64 standard renders; 35 special-profile rows use combine-retention.py."""
import argparse,functools,gzip,importlib.util,json
from collections import defaultdict,Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory
import re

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
    mode=p.add_mutually_exclusive_group()
    mode.add_argument("--plan-only",action="store_true")
    mode.add_argument("--smoke-id",action="append",default=[],help="Exact diagnostic only; cannot seal cumulative retention")
    a=p.parse_args()
    base=a.release/"zig-browser-compliance-v5/standards"
    root=base/"goal-css56"
    spec=importlib.util.spec_from_file_location("census",root/"original-census.py")
    c=importlib.util.module_from_spec(spec);spec.loader.exec_module(c)
    x=c.load_helpers(a.workspace);m=x.m;w=x.wpt
    ledger=read(a.v57_ledger)
    v58root=base/"goal-css58"
    v58path=v58root/"release-css-progress.json"
    v58=read(v58path)
    v56=read(root/"release-css-progress.json")
    parent=read(base/"goal-css55/release-css-progress.json")
    assert parent["denominator"]==40514 and parent["verified"]==1320
    assert ledger["revision"]==w.REVISION and ledger["denominator"]==40514 and ledger["verified"]==1910
    blobs=w.git_blobs(m.GIT);inv=m.helper.pin(m.INVENTORY,blobs)
    kind={r["path"]:r["type"] for r in inv["files"]}
    frozen={r["url"]:r for r in inv["eligible"]}
    assert v58["revision"]==w.REVISION and v58["denominator"]==40514 and v58["chromium_sha256"]==m.helper.CHROME_SHA
    assert len(set(v58["verified_urls"]))==v58["verified"]==2052
    assert v58["proof_sha256"]["v57-ledger"]==m.digest(a.v57_ledger)
    assert set(ledger["verified_urls"])<=set(v58["verified_urls"])
    v59root=base/"goal-css59"
    v59path=v59root/"release-css-progress.json"
    v59=read(v59path)
    assert v59["revision"]==w.REVISION and v59["denominator"]==40514 and v59["chromium_sha256"]==m.helper.CHROME_SHA
    assert len(set(v59["verified_urls"]))==v59["verified"]==2190
    assert v59["proof_sha256"]["v58-ledger"]==m.digest(v58path)
    assert set(v58["verified_urls"])<=set(v59["verified_urls"])
    special=set().union(*(v59["added_by_lane"][lane] for lane in ("rect-only","math-fallback","canonical-ahem")))
    assert len(special)==28
    v60root=base/"goal-css60"
    v60path=v60root/"release-css-progress.json"
    v60=read(v60path)
    assert v60["revision"]==w.REVISION and v60["denominator"]==40514 and v60["chromium_sha256"]==m.helper.CHROME_SHA
    assert len(set(v60["verified_urls"]))==v60["verified"]==2282
    assert v60["proof_sha256"]["v59-ledger"]==m.digest(v59path)
    assert set(v59["verified_urls"])<=set(v60["verified_urls"])
    assert len(v60["added_by_lane"]["symbols-fallback"])==7 and not special.intersection(v60["added_by_lane"]["symbols-fallback"])
    special.update(v60["added_by_lane"]["symbols-fallback"])
    v61root=base/"goal-css61"
    v61path=v61root/"release-css-progress.json"
    v61=read(v61path)
    assert m.digest(v61path)=="3b10d085479654e3ee12341339bf32c72abf80f907691b7f1448e09f4cee0f5b"
    assert v61["revision"]==w.REVISION and v61["denominator"]==40514 and v61["chromium_sha256"]==m.helper.CHROME_SHA
    assert len(set(v61["verified_urls"]))==v61["verified"]==2375
    assert v61["proof_sha256"]["v60-ledger"]==m.digest(v60path)
    assert set(v60["verified_urls"])<=set(v61["verified_urls"])
    v62root=base/"goal-css62"
    v62path=v62root/"release-css-progress.json"
    v62=read(v62path)
    assert m.digest(v62path)=="7568af3d36fe4c18be700d5d82edf1d6ba5bd5925716faff995426aceaa7602f"
    assert v62["revision"]==w.REVISION and v62["denominator"]==40514 and v62["chromium_sha256"]==m.helper.CHROME_SHA
    assert len(set(v62["verified_urls"]))==v62["verified"]==2408
    assert v62["proof_sha256"]["v61-ledger"]==m.digest(v61path)
    assert set(v61["verified_urls"])<=set(v62["verified_urls"])
    v63root=base/"goal-css63"
    v63path=v63root/"release-css-progress.json"
    v63=read(v63path)
    assert m.digest(v63path)=="1d1a3159b51b7e6a30743405c504a101adfbb0d8e3d2c43eceb3f3a2747c874f"
    assert v63["revision"]==w.REVISION and v63["denominator"]==40514 and v63["chromium_sha256"]==m.helper.CHROME_SHA
    assert len(set(v63["verified_urls"]))==v63["verified"]==2428
    assert v63["proof_sha256"]["v62-ledger"]==m.digest(v62path)
    assert set(v62["verified_urls"])<=set(v63["verified_urls"])
    v64root=base/"goal-css64"
    v64path=v64root/"release-css-progress.json"
    v64=read(v64path)
    assert m.digest(v64path)=="cf995aa75b62611ffacd2dd6498955c6e3a375123b7a58525eaaceb7a356a6d7"
    assert v64["revision"]==w.REVISION and v64["denominator"]==40514 and v64["chromium_sha256"]==m.helper.CHROME_SHA
    assert len(set(v64["verified_urls"]))==v64["verified"]==2459
    assert v64["proof_sha256"]["v63-ledger"]==m.digest(v63path)
    assert set(v63["verified_urls"])<=set(v64["verified_urls"])
    render={i for i in v64["verified_urls"] if kind[i[1:]]=="reftest"}-special
    assert len(special)==35 and len(render)==1633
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
    assert len(plan)==1181
    for lane,name,count,plain,bold_ahem in (
        ("first-letter","regular",98,regular,False),
        ("visible-overflow","plain-bold",13,regular+bold,False),
        ("alpha","none",12,(),False),
        ("stock-ahem","ahem-role-bold",2,regular+bold,True),
    ):
        path=v58root/(name+".json.gz")
        assert v58["proof_sha256"][lane]==m.digest(path)
        q=read(path)
        assert q["native_sha256"]==v58["integrated_renderer_sha256"]
        assert q["revision"]==w.REVISION and q["denominator"]==40514 and q["chromium_sha256"]==m.helper.CHROME_SHA
        assert bool(q.get("profile_plain_noto"))==(plain==regular+bold)
        assert bool(q.get("profile_plain_regular_only"))==(plain==regular)
        assert bool(q.get("profile_ahem_bold"))==bold_ahem
        assert bool(q.get("strict_ahem_role"))==(lane=="stock-ahem")
        ids=set(v58["added_by_lane"][lane])
        assert ids==set(q["new_verified_ids"]) and len(ids)==count and ids.isdisjoint(plan)
        admitted={r["url"]:r for r in q["results"] if r["url"] in ids}
        assert set(admitted)==ids
        for r in admitted.values():
            assert witness(r["native"]) and witness(r["chromium"])
            if lane=="stock-ahem":
                assert any(r[side+"_ahem"] for side in ("test","reference"))
                assert all(r["native"]["pinned_ahem_outline_by_side"][side] and r["chromium"]["font_requested_by_side"][side]
                           for side in ("test","reference") if r[side+"_ahem"])
            flags=[]
            for side in ("test","reference"):
                opt="--static-xhtml" if r[side+"_mime"]=="application/xhtml+xml" else "--recover-static-html"
                fonts=(ahem if bold_ahem else x.AHEM_FLAGS) if r[side+"_ahem"] else plain
                flags.append(standard+(opt,)+fonts)
            add("v58-"+lane,r,flags)
    for lane,name,count,plain,bold_ahem,strict in (
        ("targeted-none","none",8,(),False,False),
        ("targeted-plain","plain-bold",12,regular+bold,False,False),
        ("targeted-bold","plain-and-ahem-bold",25,regular+bold,True,False),
        ("targeted-whitespace","ahem-role-bold",2,regular+bold,True,True),
        ("wide","wide-final",46,regular+bold,False,False),
    ):
        path=v59root/(name+".json.gz")
        assert m.digest(path)==v59["proof_sha256"][lane]
        q=read(path)
        assert q["native_sha256"]==v59["integrated_renderer_sha256"] and q["prior_sha256"]==m.digest(v58path)
        assert q["revision"]==w.REVISION and q["denominator"]==40514 and q["chromium_sha256"]==m.helper.CHROME_SHA
        assert bool(q["profile_plain_noto"])==(plain==regular+bold)
        assert not q["profile_plain_regular_only"] and bool(q["profile_ahem_bold"])==bold_ahem
        assert bool(q["strict_ahem_role"])==strict
        ids=set(v59["added_by_lane"][lane])
        assert ids<=set(q["new_verified_ids"]) and len(ids)==count and ids.isdisjoint(plan)
        admitted={r["url"]:r for r in q["results"] if r["url"] in ids}
        assert set(admitted)==ids
        for r in admitted.values():
            assert witness(r["native"]) and witness(r["chromium"])
            if strict:
                assert any(r[side+"_ahem"] for side in ("test","reference"))
                assert all(r["native"]["pinned_ahem_outline_by_side"][side] and r["chromium"]["font_requested_by_side"][side]
                           for side in ("test","reference") if r[side+"_ahem"])
            flags=[]
            for side in ("test","reference"):
                opt="--static-xhtml" if r[side+"_mime"]=="application/xhtml+xml" else "--recover-static-html"
                fonts=(ahem if bold_ahem else x.AHEM_FLAGS) if r[side+"_ahem"] else plain
                flags.append(standard+(opt,)+fonts)
            add("v59-"+lane,r,flags)
    for lane,count,bold_ahem in (
        ("empty-clear",2,False), ("capped-parent",1,True), ("text-overflow",27,True),
        ("adjacent-height",29,True), ("fractional-height",9,True), ("wide",11,False),
    ):
        path=v60root/(("wide-final" if lane=="wide" else lane)+".json.gz")
        assert m.digest(path)==v60["proof_sha256"][lane]
        q=read(path)
        assert q["native_sha256"]==v60["integrated_renderer_sha256"] and q["prior_sha256"]==m.digest(v59path)
        assert q["revision"]==w.REVISION and q["denominator"]==40514 and q["chromium_sha256"]==m.helper.CHROME_SHA
        assert q["profile_plain_noto"] and not q["profile_plain_regular_only"]
        assert bool(q["profile_ahem_bold"])==bold_ahem and not q["strict_ahem_role"]
        ids=set(v60["added_by_lane"][lane])
        assert ids<=set(q["new_verified_ids"]) and len(ids)==count and ids.isdisjoint(plan)
        admitted={r["url"]:r for r in q["results"] if r["url"] in ids}
        assert set(admitted)==ids
        strict_count=0
        for r in admitted.values():
            assert witness(r["native"]) and witness(r["chromium"])
            strict=lane=="adjacent-height" and any(r[side+"_ahem"] for side in ("test","reference"))
            strict_count+=strict
            if strict:
                assert all(r["native"]["pinned_ahem_outline_by_side"][side] and
                           r["chromium"]["font_requested_by_side"][side] and
                           r["chromium"]["ahem_stylesheet_requested_by_side"][side]
                           for side in ("test","reference") if r[side+"_ahem"])
            flags=[]
            for side in ("test","reference"):
                opt="--static-xhtml" if r[side+"_mime"]=="application/xhtml+xml" else "--recover-static-html"
                fonts=(ahem if bold_ahem else x.AHEM_FLAGS) if r[side+"_ahem"] else regular+bold
                flags.append(standard+(opt,)+fonts)
            add("v60-"+lane+("-strict-ahem" if strict else ""),r,flags)
        assert strict_count==(5 if lane=="adjacent-height" else 0)
    for lane,filename,count,plain,bold_ahem in (
        ("selector-clearance-render","plain.exact.json.gz",27,regular+bold,False),
        ("padding-and-zero-render","bold.exact.json.gz",47,regular+bold,True),
        ("lab-color-render","regular.exact.json.gz",12,regular,False),
    ):
        path=v61root/filename
        assert m.digest(path)==v61["proof_sha256"][lane]
        q=read(path)
        assert q["native_sha256"]==v61["integrated_renderer_sha256"] and q["prior_sha256"]==m.digest(v60path)
        assert q["revision"]==w.REVISION and q["denominator"]==40514 and q["chromium_sha256"]==m.helper.CHROME_SHA
        assert bool(q["profile_plain_noto"])==(plain==regular+bold)
        assert bool(q["profile_plain_regular_only"])==(plain==regular)
        assert bool(q["profile_ahem_bold"])==bold_ahem and not q["strict_ahem_role"]
        ids=set(v61["added_by_lane"][lane])
        assert ids<=set(q["new_verified_ids"]) and len(ids)==count and ids.isdisjoint(plan)
        admitted={r["url"]:r for r in q["results"] if r["url"] in ids}
        assert set(admitted)==ids
        strict_count=0
        for row in admitted.values():
            assert witness(row["native"]) and witness(row["chromium"])
            strict=any(row[side+"_ahem"] for side in ("test","reference"))
            strict_count+=strict
            if strict:
                assert all(row["native"]["pinned_ahem_outline_by_side"][side] and
                           row["chromium"]["font_requested_by_side"][side] and
                           row["chromium"]["ahem_stylesheet_requested_by_side"][side]
                           for side in ("test","reference") if row[side+"_ahem"])
            flags=[]
            for side in ("test","reference"):
                opt="--static-xhtml" if row[side+"_mime"]=="application/xhtml+xml" else "--recover-static-html"
                fonts=(ahem if bold_ahem else x.AHEM_FLAGS) if row[side+"_ahem"] else plain
                flags.append(standard+(opt,)+fonts)
            add("v61-"+lane+("-strict-ahem" if strict else ""),row,flags)
        assert strict_count==(3 if bold_ahem else 0)
    for lane,filename,count,plain,bold_ahem in (
        ("forgiving-nesting","forgiving.final.json.gz",1,regular+bold,False),
        ("empty-sibling-overlap","layout.final.json.gz",8,regular+bold,True),
        ("predefined-sdr-paint","color.final.json.gz",24,regular,False),
    ):
        path=v62root/filename
        assert m.digest(path)==v62["proof_sha256"][lane]
        q=read(path)
        assert q["native_sha256"]==v62["integrated_renderer_sha256"] and q["prior_sha256"]==m.digest(v61path)
        assert q["revision"]==w.REVISION and q["denominator"]==40514 and q["chromium_sha256"]==m.helper.CHROME_SHA
        assert bool(q["profile_plain_noto"])==(plain==regular+bold)
        assert bool(q["profile_plain_regular_only"])==(plain==regular)
        assert bool(q["profile_ahem_bold"])==bold_ahem and not q["strict_ahem_role"]
        ids=set(v62["added_by_lane"][lane])
        assert ids<=set(q["new_verified_ids"]) and len(ids)==count and ids.isdisjoint(plan)
        admitted={r["url"]:r for r in q["results"] if r["url"] in ids}
        assert set(admitted)==ids
        for row in admitted.values():
            assert witness(row["native"]) and witness(row["chromium"])
            assert not any(row[side+"_ahem"] for side in ("test","reference"))
            flags=[]
            for side in ("test","reference"):
                opt="--static-xhtml" if row[side+"_mime"]=="application/xhtml+xml" else "--recover-static-html"
                flags.append(standard+(opt,)+plain)
            add("v62-"+lane,row,flags)
    lane="stretch-render"
    p63=v63root/"stretch.final.json.gz"
    assert m.digest(p63)==v63["proof_sha256"][lane]
    q=read(p63)
    assert q["native_sha256"]==v63["integrated_renderer_sha256"] and q["prior_sha256"]==m.digest(v62path)
    assert q["revision"]==w.REVISION and q["denominator"]==40514 and q["chromium_sha256"]==m.helper.CHROME_SHA
    assert q["profile_plain_noto"] and not q["profile_plain_regular_only"]
    assert not q["profile_ahem_bold"] and not q["strict_ahem_role"]
    ids=set(v63["added_by_lane"][lane])
    assert ids<=set(q["new_verified_ids"]) and len(ids)==5 and ids.isdisjoint(plan)
    admitted={r["url"]:r for r in q["results"] if r["url"] in ids}
    assert set(admitted)==ids
    for row in admitted.values():
        assert witness(row["native"]) and witness(row["chromium"])
        assert not any(row[side+"_ahem"] for side in ("test","reference"))
        flags=[standard+(("--static-xhtml" if row[side+"_mime"]=="application/xhtml+xml" else "--recover-static-html"),)+regular+bold
               for side in ("test","reference")]
        add("v63-"+lane,row,flags)
    for lane,filename,count,strict in (
        ("vertical-align-plain","vertical-plain-final.json.gz",1,False),
        ("vertical-align-ahem","vertical-ahem-final.json.gz",30,True),
    ):
        path=v64root/filename
        assert m.digest(path)==v64["proof_sha256"][lane]
        q=read(path)
        assert q["native_sha256"]==v64["integrated_renderer_sha256"] and q["prior_sha256"]==m.digest(v63path)
        assert q["revision"]==w.REVISION and q["denominator"]==40514 and q["chromium_sha256"]==m.helper.CHROME_SHA
        assert q["profile_plain_noto"] and not q["profile_plain_regular_only"] and q["profile_ahem_bold"]
        assert q["strict_ahem_role"] is strict
        ids=set(v64["added_by_lane"][lane])
        assert ids<=set(q["new_verified_ids"]) and len(ids)==count and ids.isdisjoint(plan)
        admitted={r["url"]:r for r in q["results"] if r["url"] in ids}
        assert set(admitted)==ids
        for row in admitted.values():
            assert witness(row["native"]) and witness(row["chromium"])
            assert any(row[side+"_ahem"] for side in ("test","reference")) is strict
            if strict:
                assert all(row["native"]["pinned_ahem_outline_by_side"][side] and
                           row["chromium"]["font_requested_by_side"][side] and
                           row["chromium"]["ahem_stylesheet_requested_by_side"][side]
                           for side in ("test","reference") if row[side+"_ahem"])
            flags=[]
            for side in ("test","reference"):
                opt="--static-xhtml" if row[side+"_mime"]=="application/xhtml+xml" else "--recover-static-html"
                fonts=ahem if row[side+"_ahem"] else regular+bold
                flags.append(standard+(opt,)+fonts)
            add("v64-"+lane+("-strict-ahem" if strict else ""),row,flags)
    # Capture alpha as well for historical authorized solid-color witnesses.
    spec=importlib.util.spec_from_file_location("rgba_census",Path(__file__).with_name("static-census.py"))
    color=importlib.util.module_from_spec(spec);spec.loader.exec_module(color)
    w.pixels=lambda path:color.rgba_pixels(path,w.WIDTH,w.HEIGHT)
    assert set(plan)==render,(len(plan),sorted(render-set(plan)),sorted(set(plan)-render))
    print(f"Mapped {len(plan)} historical original render IDs each to one or more exact profiles",flush=True)

    if a.plan_only:
        report={"score":False,"population":len(plan),"revision":w.REVISION,"denominator":40514,"base_ledger_sha256":m.digest(v64path),
                "profiles_by_lane":dict(Counter(l for rows in plan.values() for l,_,_ in rows))}
        a.output.write_text(json.dumps(report,sort_keys=True,indent=2)+"\n")
        return

    def ahem_outline(svg):
        return bool(isinstance(svg,str) and re.search(r'href="#n[tu]3-',svg))

    @functools.lru_cache(maxsize=64)
    def raster(path, flags, sha):
        raw=w.verified_bytes(m.SOURCE/path,blobs[path])
        if sha:assert m.sha(raw)==sha
        with TemporaryDirectory(prefix="v56-native-retain-") as t:
            p=Path(t)
            picture=w.zig_pixels(exe,m.RASTER,raw,p,"endpoint",native_args=flags)
            svg=p/"endpoint.svg"
            return picture, bool(svg.exists() and ahem_outline(svg.read_text()))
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
                observed=[lookup(r[s],tuple(flags),r.get(s+"_sha256")) for s,flags in zip(("test","reference"),args,strict=True)]
                pair,outlines=map(list,zip(*observed,strict=True))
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
                    if (lane.startswith(("v57-wide-original","v58-","v59-","v60-","v61-","v62-","v63-","v64-")) and r["operator"]=="!=" and proof["status"]=="pass"
                        and any(proof[s+"_rgb_sha256"]!=r["chromium"][s+"_rgb_sha256"] for s in ("test","reference"))):
                        proof.update(status="mismatch",mode="historical_mismatch_requires_same_endpoint_cross_engine_identity")
                if lane in {"v58-stock-ahem","v59-targeted-whitespace","v60-adjacent-height-strict-ahem","v61-padding-and-zero-render-strict-ahem","v64-vertical-align-ahem-strict-ahem"} and proof["status"]=="pass":
                    proof["pinned_ahem_outline_by_side"]=dict(zip(("test","reference"),outlines,strict=True))
                    if not all(ok for side,ok in proof["pinned_ahem_outline_by_side"].items() if r[side+"_ahem"]):
                        proof.update(status="mismatch",mode="historical_ahem_role_not_reproduced")
            except Exception as e:proof={"status":"error","reason":type(e).__name__}
            info=dict(lane=lane,test_git_blob=blobs[r["test"]][1],reference_git_blob=blobs[r["reference"]][1],reference=r["reference"],operator=r["operator"],native=proof)
            outcomes.append(info)
            if witness(proof):return {"url":key,"retained":True,"attempts":outcomes}
        return {"url":key,"retained":False,"attempts":outcomes}
    if a.smoke_id:
        subset=set(a.smoke_id)
        assert len(subset)==len(a.smoke_id) and subset<=set(plan) and len(subset)<=8
        plan={id:plan[id] for id in subset}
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
            result={key:(im,ahem_outline(lookup[key])) for key,im in zip(lookup,imgs,strict=True)}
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
    report=dict(revision=w.REVISION,denominator=40514,chromium_sha256=m.helper.CHROME_SHA,native_sha256=native_sha,inkscape_mode="batch-action" if a.batch else "single-export",population=len(plan),base_ledger_sha256=m.digest(v64path),retained=len(plan)-len(lost),lost_ids=lost,results=results)
    if a.smoke_id:report.update(score=False,validation_scope="selected_smoke",cumulative_population=len(render))
    a.output.write_bytes(gzip.compress(json.dumps(report,sort_keys=True,separators=(",",":")).encode()+b"\n",mtime=0))
    print(f"Retained {report['retained']}/{len(plan)} original render relations; losses: {lost}",flush=True)
    raise SystemExit(bool(lost))

if __name__=="__main__":main()
