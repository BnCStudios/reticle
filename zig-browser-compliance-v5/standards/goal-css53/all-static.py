#!/usr/bin/env python3
"""Sealed 4,716-pair static CSS census and uncredited exact replay."""
from __future__ import annotations
import argparse, collections, concurrent.futures, gzip, hashlib, importlib.util, json, re, subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import quote
D=Path(__file__).resolve().parent; ROOT=next(p for p in D.parents if (p/"zig-browser-compliance-v5").is_dir())
ST=ROOT/"zig-browser-compliance-v5/standards"
spec=importlib.util.spec_from_file_location("guard",ST/"goal-css45/values-reftests.py")
helper=importlib.util.module_from_spec(spec);spec.loader.exec_module(helper)
wpt=helper.wpt
BASELINE=ROOT/"wide-conformance-v52/combined/out/bin/zig-styled-browser"
BASE_PIN="32227480d554631970b58d873e06620bc0fdbd899186449a46451195d18dd774"
INVENTORY=ROOT/"wide-conformance-v16/css-inventory-v15.json"
SEALED=ST/"goal-css52/release-css-progress.json"
SOURCE=ROOT/"wpt-css-corpus-v12"/("wpt-"+wpt.REVISION)
GIT=ROOT/"chromium-reference-local/wpt-official-v7/source"
CHROME=next((ROOT/"chromium-reference-local/browsers").rglob("chrome-headless-shell-linux64/chrome-headless-shell"))
RASTER=Path("/usr/bin/inkscape")
PROFILE={"default":(),"standards":("--certify-static","--standards-body-flow")}
sha=lambda raw:hashlib.sha256(raw).hexdigest()
digest=lambda path:sha(path.read_bytes())

def seal_inputs():
    prior=json.loads(SEALED.read_bytes())
    assert prior["revision"]==wpt.REVISION and prior["integrated_renderer_sha256"]==BASE_PIN
    assert prior["denominator"]==40514 and len(prior["verified_urls"])==len(set(prior["verified_urls"]))==671
    assert digest(BASELINE)==BASE_PIN and digest(CHROME)==prior["chromium_sha256"]==helper.CHROME_SHA
    blobs=wpt.git_blobs(GIT)
    old=helper.pin(INVENTORY,blobs)
    rows=old["eligible"]
    assert len(rows)==len({r["url"] for r in rows})==4716
    sources={}
    for row in rows:
        if row["operator"] not in {"==","!="} or wpt.source_path(row["url"])!=row["test"]:
            raise ValueError("sealed pair identity invalid")
        for role in ("test","reference"):
            path=row[role]
            if blobs[path][1]!=row[role+"_blob"]:raise ValueError("wrong endpoint blob")
            if path in sources:continue
            raw=wpt.verified_bytes(SOURCE/path,blobs[path])
            if wpt.safety(raw):raise ValueError("sealed file fails historical safety")
            sources[path]=raw
    return rows,set(prior["verified_urls"]),sources

def snapshot(exe,raw,profile):
    try:
        p=subprocess.run([str(exe),"snapshot","--viewport",str(wpt.WIDTH),str(wpt.HEIGHT),*profile],
                         input=raw,capture_output=True,timeout=7)
        if p.returncode==0:
            text=json.loads(p.stdout).get("svg","")
            if not isinstance(text,str) or len(text)<10 or len(text)>4_000_000:return "error:missing_or_oversize_svg"
            return "admitted"
        error=p.stderr.decode(errors="replace")
        tag=re.search(r"zig-styled-browser:\s+([A-Za-z0-9_]+)",error)
        if p.returncode==1 and tag and not p.stdout:
            inner=re.search(r"normalized rule \d+, byte \d+: (\w+)",error)
            return "unsupported:"+tag[1]+(":"+inner[1] if inner else "")
        return "error:exit_"+str(p.returncode)
    except (ValueError,OSError,subprocess.SubprocessError) as e:return "error:"+type(e).__name__

def inventory_report(exe,rows,sources,verified,jobs):
    paths=sorted(sources)
    def each(path):
        raw=sources[path]
        return {"sha256":sha(raw),**{mode:snapshot(exe,raw,p) for mode,p in PROFILE.items()}}
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        docs=dict(zip(paths,pool.map(each,paths),strict=True))
    admissions={};profile_tally={};styles={};families={}
    for mode in PROFILE:
        accepted=set()
        counts=collections.Counter();diagnostics=collections.Counter();by_family=collections.Counter()
        for r in rows:
            key=r["url"]; sides=[docs[r[s]][mode] for s in ("test","reference")]
            pair_ok=all(s=="admitted" for s in sides)
            prefix="already_credited" if key in verified else "uncredited"
            if pair_ok:accepted.add(key)
            counts[prefix+((":both_admitted") if pair_ok else ":at_least_one_refused")]+=1
            if not pair_ok and prefix=="uncredited":
                diagnostics.update(x for x in sides if x!="admitted")
                by_family[tuple(r["test"].split("/")[:2])[1]]+=1
        admissions[mode]=sorted(accepted)
        profile_tally[mode]=counts;styles[mode]=diagnostics;families[mode]=by_family
    candidates=sorted(set().union(*(set(x) for x in admissions.values()))-verified)
    return {"document_outcomes":docs,"admitted_ids_by_profile":admissions,"uncredited_candidate_ids":candidates,
            "profile_tally":profile_tally,"uncredited_blocked_style_reasons":styles,"uncredited_blocked_families":families}

def png_native(exe,row,sources,mode):
    try:
        with TemporaryDirectory(prefix="v53-native-") as path:
            got=[wpt.zig_pixels(exe,RASTER,sources[row[s]],Path(path),s,native_args=PROFILE[mode]) for s in ("test","reference")]
        blocked={k:x for k,x in zip(("test","reference"),got) if isinstance(x,dict)}
        if blocked:return {"status":"raster_stage_refused","details":blocked}
        return wpt.pair_status(*got,row["operator"])
    except (OSError,ValueError,subprocess.SubprocessError,KeyError) as e:
        return {"status":"error","error":type(e).__name__}

def reference(rows,sources):
    from playwright.sync_api import Error as PWError,sync_playwright
    server,worker,pages=wpt.serve()
    origin=f"http://127.0.0.1:{server.server_port}"
    try:
        with sync_playwright() as pw,TemporaryDirectory(prefix="v53-chromium-") as d:
            chromium=pw.chromium.launch(executable_path=str(CHROME),headless=True,chromium_sandbox=True,
                args=["--disable-background-networking","--disable-sync","--no-first-run","--no-default-browser-check",
                      "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
            try:
                for row in rows:
                    urls=["/"+quote(row[s],safe="/") for s in ("test","reference")]
                    for url,side in zip(urls,("test","reference")):pages[url]=sources[row[side]]
                    allow={origin+u for u in urls};seen=[];denied=[]
                    ctx=chromium.new_context(viewport={"width":wpt.WIDTH,"height":wpt.HEIGHT},device_scale_factor=1,
                                            java_script_enabled=False,service_workers="block")
                    def route(r):
                        if r.request.method=="GET" and r.request.url in allow:
                            seen.append(r.request.url);r.continue_()
                        else:denied.append((r.request.method,r.request.url));r.abort()
                    ctx.route("**/*",route)
                    pictures=[]
                    try:
                        for i,url in enumerate(urls):
                            page=ctx.new_page();resp=page.goto(origin+url,wait_until="load",timeout=8000)
                            if resp is None or not resp.ok or page.url!=origin+url or resp.headers.get("content-type")!="text/html; charset=UTF-8":
                                raise ValueError("wrong_live_document_or_mime")
                            pic=Path(d)/f"side{i}.png";page.screenshot(path=pic,timeout=8000);page.close()
                            pictures.append(wpt.pixels(pic))
                        if denied or len(seen)!=2 or set(seen)!=allow:raise ValueError("unexpected_request")
                        row["chromium"]={**wpt.pair_status(*pictures,row["operator"]),"requested_only_original_pair":True}
                    except (ValueError,OSError,PWError) as e:
                        row["chromium"]={"status":"error","error":type(e).__name__,"denied":denied,"seen":seen}
                    finally:
                        ctx.close()
                        for url in urls:pages.pop(url,None)
            finally:chromium.close()
    finally:server.shutdown();server.server_close();worker.join()

def compressed_json(path,data):
    raw=(json.dumps(data,separators=(",",":"),sort_keys=True)+"\n").encode()
    tmp=path.with_name(path.name+".tmp");tmp.write_bytes(gzip.compress(raw,compresslevel=4,mtime=0));tmp.replace(path)

def main():
    a=argparse.ArgumentParser(description=__doc__)
    a.add_argument("--candidate",type=Path,default=BASELINE)
    a.add_argument("--preflight",type=Path,required=True)
    a.add_argument("--output",type=Path,required=True)
    a.add_argument("--use-existing-preflight",action="store_true")
    a.add_argument("--jobs",type=int,default=3,choices=(1,2,3))
    a.add_argument("--preflight-only",action="store_true")
    args=a.parse_args(); rows,verified,sources=seal_inputs()
    executable=args.candidate.resolve(strict=True); candidate_pin=digest(executable)
    stamp={"revision":wpt.REVISION,"denominator":40514,"inventory_sha256":digest(INVENTORY),"prior_sha256":digest(SEALED),
           "native_sha256":candidate_pin,"chromium_sha256":helper.CHROME_SHA,
           "sealed_pairs":len(rows),"unique_document_count":len(sources),"prior_verified_overlap":sum(r["url"] in verified for r in rows),"profiles":PROFILE}
    if args.use_existing_preflight:
        pre=json.loads(gzip.decompress(args.preflight.read_bytes()))
        metadata=json.loads(json.dumps(stamp))
        if any(pre[k]!=val for k,val in metadata.items()):raise ValueError("preflight binding changed")
    else:
        pre={**stamp,**inventory_report(executable,rows,sources,verified,args.jobs)}
        if digest(executable)!=candidate_pin:raise ValueError("frozen candidate changed")
        compressed_json(args.preflight,pre)
    print("Native census, zero score",pre["profile_tally"],"uncredited candidate union",len(pre["uncredited_candidate_ids"]),flush=True)
    if args.preflight_only:return
    candidates=set(pre["uncredited_candidate_ids"])
    accepted={k:set(vs) for k,vs in pre["admitted_ids_by_profile"].items()}
    todo=[]
    for row in rows:
        if row["url"] not in candidates:continue
        if row["url"] in verified:raise ValueError("prior-credit duplication")
        todo.append({**row,**{side+"_sha256":sha(sources[row[side]]) for side in ("test","reference")},
                     "admitted_profiles":[mode for mode in PROFILE if row["url"] in accepted[mode]]})
    def capture(row):return {**row,"native":{m:png_native(executable,row,sources,m) for m in row["admitted_profiles"]}}
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as workers:
        todo=list(workers.map(capture,todo))
    print("Fresh native pixel outcomes",collections.Counter(p["status"] for r in todo for p in r["native"].values()),flush=True)
    reference(todo,sources)
    verified_ids=[]
    for row in todo:
        proof=[m for m,p in row["native"].items() if p["status"]=="pass"]
        kind=row["chromium"]["status"]
        if kind=="pass" and proof:
            verified_ids.append(row["url"]);row["paired"]="both_match_upstream_relationship";row["verified_profiles"]=proof
        elif kind=="pass":row["paired"]="native_relationship_did_not_match"
        elif kind=="mismatch":row["paired"]="chromium_reference_gap"
        else:row["paired"]="reference_"+kind
    if digest(executable)!=candidate_pin or digest(CHROME)!=helper.CHROME_SHA:raise ValueError("binary changed")
    summary={"fresh_two_engine_pairs":len(todo),"fresh_chromium_outcomes":collections.Counter(r["chromium"]["status"] for r in todo),
             "paired_outcomes":collections.Counter(r["paired"] for r in todo),"newly_verified_count":len(verified_ids)}
    result={**stamp,**summary,"preflight_gzip_sha256":digest(args.preflight),"new_verified_ids":sorted(verified_ids),"results":todo}
    wpt.write_json(args.output,result)
    print(summary,flush=True)
if __name__=="__main__":main()
