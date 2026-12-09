"""Exact WPT CSS values reftests with audited static comment admission."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
import hashlib
import json
from pathlib import Path
import re
import sys
import subprocess
from tempfile import TemporaryDirectory
from xml.etree.ElementTree import ParseError
from urllib.parse import urlsplit

D=Path(__file__).resolve().parent.parent
sys.path.insert(0,str(D))
sys.path.insert(0,str(D.parent))
import wide_css as wpt
from chromium_gate import chromium_identity

PIN="46753f0c92ffbe58c0420f59cb117b947eb6016cf68b966364a7457b49616737"
CHROME_SHA="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
TOTAL=40514
FAMILIES={"css-values","css-env","css-sizing","css-variables","css-cascade","css-conditional","css-color-adjust"}
FILE_FORMAT=re.compile(r"\.html?$",re.I)
NONSTANDARD_RESOURCE=re.compile(r"(?:^|[/.])(?:headers|sub|https|serviceworker)(?:[./]|$)",re.I)
SOURCE_PROFILE=("--certify-static","--standards-body-flow")
DEFAULT_NETWORK=wpt.css_references_network


def safe_css_comments(raw):
    # Vet rather than modify payload. CSS comments are removed only from the
    # detector's copy, preserving quoted literals. Escapes are still refused.
    out=[]
    i=0
    quote=None
    while i<len(raw):
        x=raw[i]
        if x=="\\":return True
        if not quote and raw.startswith("/*",i):
            j=raw.find("*/",i+2)
            if j<0:return True
            i=j+2
            continue
        if x in ("'",'"'):
            if quote==x:quote=None
            elif quote is None:quote=x
        out.append(x);i+=1
    if quote:return True
    return DEFAULT_NETWORK("".join(out))


def pin(path,blobs):
    raw=path.read_bytes()
    if hashlib.sha256(raw).hexdigest()!=PIN:raise ValueError("sealed WPT CSS inventory changed")
    inv=json.loads(raw)
    c=inv["counts"]
    if (inv["revision"]!=wpt.REVISION or len(inv["files"])!=58834
        or sum(c["run_variants"].values())!=TOTAL or len(inv["eligible"])!=4716
        or {i["path"]:i["blob"] for i in inv["files"]}!={k:v[1] for k,v in blobs.items()}):
        raise ValueError("invalid exact WPT denominator")
    return inv


def full_inventory(inv):
    c=inv["counts"]
    step=(TOTAL*15+999)//1000
    return dict(pinned_tracked_blobs=len(inv["files"]),manifest_variants=c["run_variants"],
                denominator=TOTAL,target_ceil_of_one_point_five_percent=step,
                sealed_static_eligibles=len(inv["eligible"]),static_exclusion_reasons=c["exclusions"])


def get_cohort(source,blobs,inv):
    kinds={x["path"]:x["type"] for x in inv["files"]}
    candidates={p:meta for p,meta in blobs.items() if p.split("/")[1] in FAMILIES and kinds[p]=="reftest"}
    _,_,types,catalog_errors,pairs=wpt.load_catalog(source,candidates)
    if catalog_errors:raise ValueError("Pinned value SourceFile classification changed")
    counts=Counter()
    existing={r["url"]:r for r in inv["eligible"]}
    eligible=[]
    for indexed in pairs:
        case=indexed["path"]
        refs=indexed["refs"]
        if len(refs)!=1 or indexed["extras"]:
            counts["nonleaf_or_custom_variant"]+=1;continue
        if wpt.source_path(indexed["url"])!=case:
            counts["unhandled_url_variant"]+=1;continue
        raw,op=refs[0]
        ref=wpt.source_path(raw)
        if ref==case or kinds.get(ref)!="support" or op not in ("==","!="):
            counts["nonleaf_or_unhandled_reference"]+=1;continue
        if any(not FILE_FORMAT.search(f) or NONSTANDARD_RESOURCE.search(f) or f+".headers" in blobs for f in (case,ref)):
            counts["unhandled_fixture_delivery"]+=1;continue
        denied=[]
        for f in (case,ref):
            body=wpt.verified_bytes(source/f,blobs[f])
            if reason:=wpt.safety(body):denied.append(reason)
        if denied:
            counts[denied[0]]+=1;continue
        row=dict(test=case,reference=ref,url=indexed["url"],operator=op,test_blob=indexed["blob"],reference_blob=blobs[ref][1])
        if row["url"] in existing and existing[row["url"]]!=row:
            raise ValueError("Archived admitted reftest pair drifted")
        eligible.append(row)
    if len(set(r["url"] for r in eligible))!=len(eligible) or len(eligible)+sum(counts.values())!=len(pairs):
        raise ValueError("Inconsistent test subset accounting")
    return eligible,existing,counts,len(pairs)


@lru_cache(maxsize=32)
def native_snapshot(native,raster,body,profile):
    # Exact unchanged bytes, one fixed viewport/profile/binary, explicit
    # script-free scope: identical reference content can share a raster.
    with TemporaryDirectory(prefix="values-pinned-native-") as name:
        return wpt.zig_pixels(native,raster,body,Path(name),"snapshot",native_args=profile)


def attempt(case,source,blobs,chrome,native,raster,server,pages,profile,archive,native_first,defer_reference=False):
    # wpt.run_pair enforces exact input hashes, static safety and CSP for each
    # side, then compares whole nonuniform raster relationships per engine.
    if native_first:
        phase=("test","reference")
        bodies=[wpt.verified_bytes(source/case[k],blobs[case[k]]) for k in phase]
        if any(wpt.safety(b) for b in bodies):
            raise ValueError("Safety classification changed before native execution")
        with TemporaryDirectory(prefix="values-native-first-") as name:
            temp=Path(name)
            try:
                images=[native_snapshot(native,raster,b,profile) for b in bodies]
                details={k:v for k,v in zip(phase,images,strict=True) if isinstance(v,dict)}
                if details:
                    status="error" if any(v["status"]=="error" for v in details.values()) else "unsupported"
                    observed={"status":status,"details":details}
                else:observed=wpt.pair_status(*images,case["operator"])
            except (OSError,ValueError,KeyError,ParseError,subprocess.SubprocessError) as e:
                observed={"status":"error","error":type(e).__name__}
            ref={"status":"pending_persistent_capture" if defer_reference and observed["status"]=="pass" else "not_attempted_after_native_nonpass"}
            if observed["status"]=="pass" and not defer_reference:
                keys=[f"/values-{case[field+'_blob']}-{field}.html" for field in phase]
                for key,body in zip(keys,bodies,strict=True):pages[key]=body
                prefix=f"http://127.0.0.1:{server.server_port}"
                try:ref=wpt.pair_status(*(wpt.chrome_pixels(chrome,prefix+k,temp,field) for k,field in zip(keys,phase,strict=True)),case["operator"])
                except (OSError,ValueError,subprocess.SubprocessError) as e:ref={"status":"error","error":type(e).__name__}
        paired="both_match_upstream_relationship" if ref["status"]==observed["status"]=="pass" else "unscored"
        raw={**case,"chromium":ref,"zig":observed,"paired":paired}
    else:
        raw=wpt.run_pair(case,source,blobs,chrome,native,raster,server,pages,native_args=profile)
    if old:=archive.get(case["url"]):
        raw["already_verified"]=old.get("chromium",{}).get("status")=="pass" and old.get("zig",{}).get("status")=="pass"
    return raw


def persistent_reference(rows,source,blobs,chrome,server,pages):
    from playwright.sync_api import Error as PlaywrightError, sync_playwright
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(chrome),headless=True,chromium_sandbox=True,
                   args=["--disable-background-networking","--disable-sync","--no-default-browser-check",
                         "--no-first-run","--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
        try:
            with TemporaryDirectory(prefix="exact-values-persistent-chrome-") as name:
                temp=Path(name)
                for row in rows:
                    if row["chromium"]["status"]!="pending_persistent_capture":continue
                    ctx=browser.new_context(viewport={"width":wpt.WIDTH,"height":wpt.HEIGHT},
                                            device_scale_factor=1,java_script_enabled=False,service_workers="block")
                    try:
                        pics=[]
                        for side in ("test","reference"):
                            body=wpt.verified_bytes(source/row[side],blobs[row[side]])
                            if wpt.safety(body):raise ValueError("safety changed before persistent reference")
                            url=f"/values-{row[side+'_blob']}-{side}.html"
                            pages[url]=body
                            page=ctx.new_page()
                            page.goto(f"http://127.0.0.1:{server.server_port}"+url,wait_until="load",timeout=8000)
                            pic=temp/(side+".png")
                            page.screenshot(path=str(pic),timeout=8000)
                            page.close()
                            pics.append(wpt.pixels(pic))
                        row["chromium"]=wpt.pair_status(*pics,row["operator"])
                        if row["chromium"]["status"]=="pass":row["paired"]="both_match_upstream_relationship"
                    except (OSError,ValueError,PlaywrightError) as error:
                        row["chromium"]=dict(status="error",error=type(error).__name__)
                    finally:ctx.close()
        finally:browser.close()


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("git-tree","source","inventory","output","chromium","native","rasterizer","baseline"):
        p.add_argument("--"+k,type=Path,required=k in {"git-tree","source","inventory","output"})
    p.add_argument("--inventory-only",action="store_true")
    p.add_argument("--sealed-cohort",type=Path)
    p.add_argument("--only-new-admitted",action="store_true")
    p.add_argument("--jobs",type=int,default=8,choices=range(1,9))
    r=p.add_mutually_exclusive_group()
    r.add_argument("--default-profile",action="store_true")
    r.add_argument("--recovered-profile",action="store_true")
    p.add_argument("--persistent-reference",action="store_true",help="Use isolated fresh contexts in one pinned Chromium process")
    p.add_argument("--native-first",action="store_true",help="Attempt fresh Chromium only when native demonstrates the expected relation")
    a=p.parse_args()
    blobs=wpt.git_blobs(a.git_tree)
    inv=pin(a.inventory,blobs)
    wpt.css_references_network=safe_css_comments
    if a.sealed_cohort:
        sealed=json.loads(a.sealed_cohort.read_bytes())
        if (sealed["wpt_revision"]!=wpt.REVISION or sealed["inventory_sha256"]!=PIN or
            sealed["denominator"]!=TOTAL or set(sealed["families"])!=FAMILIES or sealed["selected"]!=sealed["admitted"]):
            raise ValueError("untrusted or incomplete earlier value cohort")
        roster=sealed["roster"]
        existing={r["url"]:r for r in inv["eligible"]}
        refused=sealed["denied"]
        total=sealed["candidate_reftest_variants"]
        if len(roster)!=sealed["admitted"] or len({r["url"] for r in roster})!=len(roster):
            raise ValueError("inconsistent sealed value roster")
        for row in roster:
            if any(blobs[row[k]][1]!=row[k+"_blob"] for k in ("test","reference")) or wpt.source_path(row["url"])!=row["test"]:
                raise ValueError("sealed value row is outside Git pin")
    else:roster,existing,refused,total=get_cohort(a.source,blobs,inv)
    selected=[r for r in roster if not a.only_new_admitted or r["url"] not in existing]
    result=dict(wpt_revision=wpt.REVISION,inventory_sha256=PIN,**full_inventory(inv),
                families=sorted(FAMILIES),candidate_reftest_variants=total,admitted=len(roster),
                admitted_beyond_sealed=sum(r["url"] not in existing for r in roster),
                denied=dict(refused),cohort_by_module=dict(Counter(r["test"].split("/")[1] for r in roster)),
                selected=len(selected),roster=selected)
    print(json.dumps({k:v for k,v in result.items() if k!="roster"}),flush=True)
    if not a.inventory_only:
        if not all((a.chromium,a.native,a.rasterizer,a.baseline)):p.error("engines and baseline required")
        if a.native_first:
            chrome=a.chromium.resolve(strict=True)
            with chrome.open("rb") as f:digest=hashlib.file_digest(f,"sha256").hexdigest()
            # This immutable complete binary hash proves the same pin even
            # when native rejects all pairs and Chromium must not be run.
            version=wpt.CHROMIUM
        else:chrome,version,digest=chromium_identity(a.chromium,wpt.CHROMIUM)
        if digest!=CHROME_SHA:raise ValueError("wrong Chromium pin")
        baseline=json.loads(a.baseline.read_bytes())
        if baseline["wpt_revision"]!=wpt.REVISION or baseline["chromium_sha256"]!=digest:
            raise ValueError("baseline does not share the exact pins")
        archive={r["url"]:r for r in baseline["results"]}
        if a.persistent_reference and not a.native_first:p.error("--persistent-reference requires --native-first")
        profile=() if a.default_profile else SOURCE_PROFILE+(("--recover-static-html",) if a.recovered_profile else ())
        original=a.native.read_bytes()
        native_digest=hashlib.sha256(original).hexdigest()
        with TemporaryDirectory(prefix="values-frozen-native-") as binroot:
            frozen=Path(binroot)/"zig-styled-browser"
            frozen.write_bytes(original)
            frozen.chmod(0o700)
            server,worker,pages=wpt.serve()
            try:
                with ThreadPoolExecutor(max_workers=a.jobs) as pool:
                    rows=list(pool.map(lambda r:attempt(r,a.source,blobs,chrome,frozen,a.rasterizer,
                                                          server,pages,profile,archive,a.native_first,a.persistent_reference),selected))
                pending=[r for r in rows if r["chromium"]["status"]=="pending_persistent_capture"]
                if a.persistent_reference and pending:
                    try:persistent_reference(rows,a.source,blobs,chrome,server,pages)
                    except Exception as error:
                        if error.__class__.__module__.split(".")[0]!="playwright" and not isinstance(error,OSError):raise
                        for row in pending:
                            if row["chromium"]["status"]=="pending_persistent_capture":
                                row["chromium"]=dict(status="error",error=type(error).__name__)
            finally:
                server.shutdown();server.server_close();worker.join()
        passing={r["url"] for r in rows if r["paired"]=="both_match_upstream_relationship"}
        new={r["url"] for r in rows if r["url"] in passing and not r.get("already_verified")}
        result.update(chromium_sha256=digest,chromium_version=version,zig_sha256=native_digest,
                      native_profile=profile,reference_only_on_native_pass=a.native_first,persistent_pinned_chromium_contexts=a.persistent_reference,executed=len(rows),results=rows,
                      attempted_chromium=dict(Counter(r["chromium"]["status"] for r in rows)),
                      attempted_zig=dict(Counter(r["zig"]["status"] for r in rows)),
                      paired_passes=len(passing),new_paired_passes=len(new),verified_urls=sorted(passing),new_urls=sorted(new))
        print(json.dumps({k:result[k] for k in ("executed","attempted_chromium","attempted_zig","paired_passes","new_paired_passes")}),flush=True)
    wpt.write_json(a.output,result)


if __name__=="__main__":main()
