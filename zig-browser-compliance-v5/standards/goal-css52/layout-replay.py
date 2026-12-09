#!/usr/bin/env python3
"""Replay original pinned layout WPT reftests against v51 and a candidate."""
from __future__ import annotations
import argparse, collections, concurrent.futures, hashlib, importlib.util, json, re, subprocess, sys
from html.parser import HTMLParser
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import quote, urljoin, urlsplit

HERE=Path(__file__).resolve().parent
ROOT=next(p for p in HERE.parents if (p/"zig-browser-compliance-v5").is_dir())
ST=ROOT/"zig-browser-compliance-v5/standards"
SPEC=importlib.util.spec_from_file_location("v52_css_shared",ST/"goal-css45/values-reftests.py")
v=importlib.util.module_from_spec(SPEC);SPEC.loader.exec_module(v)
wpt=v.wpt
wpt.css_references_network=v.safe_css_comments
SOURCE=ROOT/"wpt-css-corpus-v12"/("wpt-"+wpt.REVISION)
GIT=ROOT/"chromium-reference-local/wpt-official-v7/source"
INVENTORY=ROOT/"wide-conformance-v16/css-inventory-v15.json"
SEALED=ST/"goal-css51/release-css-progress.json"
BASELINE=ROOT/"wide-conformance-v51/combined/out/bin/zig-styled-browser"
BASE_SHA="0116a738494554ad70b69083696dad7907dff857e4f72e882fd1d2c2487cc143"
CHROME=next((ROOT/"chromium-reference-local/browsers").rglob("chrome-headless-shell-linux64/chrome-headless-shell"))
RASTER=Path("/usr/bin/inkscape")
PROFILE=["--certify-static","--standards-body-flow"]
FAMILIES=("float","clear","nested","auto_margin","flow_root")
BLOCK_FAMILIES=("auto_margin","percent_margin","nested_block")
LANE_PATH=re.compile(r"^css/(?:CSS2|css-display|css-flow|css-box|css-sizing|css-logical|css-overflow)/")
FLOAT=r"(?i)\bfloat\s*:\s*(?!none\b)[-\w]+"
CLEAR=r"(?i)\bclear\s*:\s*(?!none\b)[-\w]+"
AUTO=r"(?i)\bmargin(?:-left|-right|-inline(?:-start|-end)?)?\s*:[^;{}]*\bauto\b"
FLOW=r"(?i)\bdisplay\s*:\s*(?:block\s+)?flow-root\b"
NEST_PROP=r"(?i)\b(?:padding(?:-\w+)?|border(?:-\w+)?|width|height|margin(?:-\w+)?|background(?:-color)?)\s*:"
PROD_PATH=re.compile(r"^css/(?:CSS2|css-display|css-flow|css-box|css-sizing|css-logical|css-overflow|css-contain|css-backgrounds|css-painting|css-borders)/")
PERCENT=r"(?i)\bmargin(?:-top|-right|-bottom|-left|-inline(?:-start|-end)?|-block(?:-start|-end)?)?\s*:[^;{}]*[-+]?\d+(?:[.]\d+)?%"
FORMAT=re.compile(r"\.(?:html?|xhtml?|xht)$",re.I)
SPECIAL=re.compile(r"(?:^|[/.])(?:headers|sub|https|serviceworker|tentative)(?:[./]|$)",re.I)
ANY_BOX={"div","article","section","main","p","pre","header","footer","aside","blockquote","table","span","ul","li","ol"}
def sha(raw):return hashlib.sha256(raw).hexdigest()
def digest(p):return sha(p.read_bytes())

class Witness(HTMLParser):
    def __init__(self,raw):
        super().__init__(convert_charrefs=True)
        self.fragments=[];self.refs=[];self.style=False;self.stack=[];self.depth=0;self.tags=collections.Counter()
        self.feed(raw.decode());self.close()
    def handle_starttag(self,tag,attrs):
        attrs=dict(attrs)
        if tag=="style":self.style=True
        if attrs.get("style"):self.fragments.append(attrs["style"])
        if tag=="link" and attrs.get("rel","").lower() in {"match","mismatch"}:
            self.refs.append((attrs.get("href",""),attrs["rel"].lower()))
        if tag in ANY_BOX:
            self.stack.append(tag);self.tags[tag]+=1;self.depth=max(self.depth,len(self.stack))
    def handle_endtag(self,tag):
        if tag=="style":self.style=False
        if tag in self.stack:
            n=len(self.stack)-1-self.stack[::-1].index(tag);self.stack=self.stack[:n]
    def handle_data(self,data):
        if self.style:self.fragments.append(data)

def hints(path,raw,production):
    w=Witness(raw)
    css="\n".join(re.sub(r"/\*.*?\*/","",f,flags=re.S) for f in w.fragments)
    families=set()
    if re.search(FLOAT,css):families.add("float")
    if re.search(CLEAR,css):families.add("clear")
    if re.search(AUTO,css):families.add("auto_margin")
    if re.search(FLOW,css):families.add("flow_root")
    if w.depth>=2 and len(re.findall(NEST_PROP,css))>=3 and (
       re.search(r"(?i)/(?:box|box-display|floats|normal-flow|visudet|visuren|css-box|css-flow)/",path) or "nested" in path):
        families.add("nested")
    if production:
        if re.search(PERCENT,css):families.add("percent_margin")
        if w.depth>=2 and len(re.findall(NEST_PROP,css))>=3 and "float" not in families and "clear" not in families and not re.search(r"(?i)display\s*:\s*(?:grid|flex|table)|display\s*:\s*inline-block",css):
            families.add("nested_block")
        families.intersection_update(BLOCK_FAMILIES)
    return sorted(families),w,css

def file_priority(path,w,css,families):
    complex_count=sum(bool(re.search(r"(?i)\b"+f,css)) for f in (
        "position\\s*:\\s*(?:absolute|fixed)","display\\s*:\\s*(?:grid|inline|flex|table)",
        "writing-mode\\s*:","border-radius\\s*:","clip-path\\s*:","contain\\s*:","transform\\s*:"))
    complex_count+=sum(w.tags[t] for t in ("table","li","ul","ol","pre"))
    simple=0 if not complex_count else complex_count
    return (simple,max(0,w.depth-2),len(css)>600,len(css),path)

def catalog():
    if digest(INVENTORY)!=v.PIN:raise ValueError("wrong inventory hash")
    all_rows=json.loads(INVENTORY.read_bytes());assert all_rows["revision"]==wpt.REVISION
    blobs=wpt.git_blobs(GIT)
    for r in all_rows["files"]:
        if blobs[r["path"]][1]!=r["blob"]:raise ValueError("wrong pinned clean roster")
    return all_rows,blobs

def enroll(inv,blobs,per_family,production=False):
    sys.path.insert(0,str(SOURCE/"tools"));import localpaths
    from manifest.sourcefile import SourceFile
    types={r["path"]:r["type"] for r in inv["files"]}
    classified=[]; candidates=[]
    for path in sorted(types):
        if types[path]!="reftest" or not (PROD_PATH if production else LANE_PATH).search(path):continue
        if not FORMAT.search(path):continue
        raw=wpt.verified_bytes(SOURCE/path,blobs[path])
        try:families,w,css=hints(path,raw,production)
        except ValueError:continue
        if not families:continue
        row={"test":path,"test_blob":blobs[path][1],"test_sha256":sha(raw),"families":families}
        classified.append(row)
        if not re.search(r"\.html?$",path,re.I):
            row["admission"]="wrong_native_mime_profile";continue
        if SPECIAL.search(path) or path+".headers" in blobs:
            row["admission"]="custom_harness_or_headers";continue
        if (reason:=wpt.safety(raw)) is not None:
            row["admission"]=reason;continue
        if len(w.refs)!=1 or w.refs[0][1]!="match":
            row["admission"]="not_exact_single_equality";continue
        href=w.refs[0][0]
        raw_url=urlsplit(href)
        resolved=urljoin("/"+path,href)
        if raw_url.scheme or raw_url.netloc or raw_url.query or raw_url.fragment or not href:
            row["admission"]="nonordinary_reference_url";continue
        ref=wpt.source_path(resolved)
        if types.get(ref)!="support" or ref==path:
            row["admission"]="reference_not_leaf_support";continue
        if not re.search(r"\.html?$",ref,re.I) or SPECIAL.search(ref) or ref+".headers" in blobs:
            row["admission"]="reference_wrong_mime_or_headers";continue
        ref_raw=wpt.verified_bytes(SOURCE/ref,blobs[ref])
        if (reason:=wpt.safety(ref_raw)) is not None:
            row["admission"]="reference_"+reason;continue
        kind,variants=SourceFile(str(SOURCE),path,"/",hash=blobs[path][1],contents=raw).manifest_items()
        variants=list(variants)
        if kind!="reftest" or len(variants)!=1:
            row["admission"]="not_one_official_variant";continue
        variant=variants[0]; rel=list(variant.references)
        if variant.url!="/"+path or len(rel)!=1 or wpt.source_path(rel[0][0])!=ref or rel[0][1]!="==" or variant.to_json()[-1]:
            row["admission"]="official_variant_not_exact_equality";continue
        row.update(admission="eligible_not_sampled",url=variant.url,reference=ref,reference_blob=blobs[ref][1],
                   reference_sha256=sha(ref_raw),source_relative_href=href,operator="==")
        candidates.append((file_priority(path,w,css,families),row))
    roster={}
    targets=collections.Counter()
    for family in (BLOCK_FAMILIES if production else FAMILIES):
        for rank,row in sorted(candidates,key=lambda x:x[0]):
            if family not in row["families"]:continue
            if targets[family]==per_family:break
            targets[family]+=1
            row["admission"]="sampled";roster[row["url"]]=row
    return classified,roster,targets

def get_source(row,side,blobs):
    p=row[side]; raw=wpt.verified_bytes(SOURCE/p,blobs[p])
    if blobs[p][1]!=row[side+"_blob"] or sha(raw)!=row[side+"_sha256"] or wpt.safety(raw):
        raise ValueError("source changed after enrollment")
    return raw

def native(row,blobs,exe,profile):
    try:
        with TemporaryDirectory(prefix="v52-layout-native-") as name:
            pics=[wpt.zig_pixels(exe,RASTER,get_source(row,side,blobs),Path(name),side,native_args=profile)
                  for side in ("test","reference")]
        details={side:p for side,p in zip(("test","reference"),pics) if isinstance(p,dict)}
        if details:return {"status":"error" if any(x["status"]=="error" for x in details.values()) else "unsupported","details":details}
        return wpt.pair_status(*pics,"==")
    except (ValueError,OSError,subprocess.SubprocessError,KeyError) as exc:return {"status":"error","error":type(exc).__name__}

def chromium(rows,blobs,chrome):
    from playwright.sync_api import Error as PWError, sync_playwright
    server,worker,pages=wpt.serve()
    origin=f"http://127.0.0.1:{server.server_port}"
    try:
        with sync_playwright() as api, TemporaryDirectory(prefix="layout-52-chrome-") as d:
            browser=api.chromium.launch(executable_path=str(chrome),headless=True,chromium_sandbox=True,
                args=["--disable-background-networking","--disable-sync","--no-first-run","--no-default-browser-check",
                      "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
            try:
                for row in rows:
                    prepared={"/"+quote(row[side],safe="/"):get_source(row,side,blobs) for side in ("test","reference")}
                    pages.update(prepared)
                    allowed={origin+u for u in prepared}
                    seen=[];denied=[]
                    ctx=browser.new_context(viewport={"width":wpt.WIDTH,"height":wpt.HEIGHT},
                                            device_scale_factor=1,java_script_enabled=False,service_workers="block")
                    def route(r):
                        if r.request.method=="GET" and r.request.url in allowed:
                            seen.append(r.request.url);r.continue_()
                        else:denied.append((r.request.method,r.request.url));r.abort()
                    ctx.route("**/*",route)
                    pics=[]
                    try:
                        for i,url in enumerate(prepared):
                            page=ctx.new_page()
                            response=page.goto(origin+url,wait_until="load",timeout=8000)
                            if response is None or not response.ok or page.url!=origin+url or response.headers.get("content-type")!="text/html; charset=UTF-8":
                                raise ValueError("wrong_live_document_or_mime")
                            filename=Path(d)/f"shard-{i}.png"
                            page.screenshot(path=filename,timeout=8000)
                            page.close()
                            pics.append(wpt.pixels(filename))
                        if denied or collections.Counter(seen)!=collections.Counter(allowed):
                            raise ValueError("unexpected_resource_request")
                        row["chromium"]={**wpt.pair_status(*pics,"=="),"requested_only_exact_pair":True}
                    except (ValueError,OSError,PWError) as err:
                        row["chromium"]={"status":"error","error":type(err).__name__,"unexpected_requests":denied,"seen":seen}
                    finally:
                        ctx.close()
                        for url in prepared:del pages[url]
            finally:browser.close()
    finally:server.shutdown();server.server_close();worker.join()

def preflight(row,blobs,exe,profile):
    results={}
    for side in ("test","reference"):
        raw=get_source(row,side,blobs)
        try:
            q=subprocess.run([str(exe),"snapshot","--viewport",str(wpt.WIDTH),str(wpt.HEIGHT),*profile],
                input=raw,capture_output=True,timeout=8)
            if q.returncode==0:
                svg=json.loads(q.stdout).get("svg","")
                results[side]={"status":"accepted" if svg else "error"}
            else:
                msg=q.stderr.decode(errors="replace")
                reason=re.search(r"zig-styled-browser:\s+([A-Za-z0-9_]+)",msg)
                results[side]={"status":"unsupported" if q.returncode==1 and reason and not q.stdout else "error",
                               "error":reason[1] if reason else "uncategorized","diagnostic":msg.strip()[-400:]}
        except (ValueError,OSError,subprocess.SubprocessError) as e:
            results[side]={"status":"error","error":type(e).__name__}
    return results

def pairing(native,reference):
    ns=native["status"]; cs=reference["status"]
    if cs=="pass" and ns=="pass":return "both_match_upstream_relationship"
    if cs=="pass" and ns=="mismatch":return "native_mismatch"
    if cs=="mismatch":return "chromium_reference_gap"
    if cs=="pass" and ns=="unsupported":return "native_unsupported"
    if cs.startswith("inconclusive_") or ns.startswith("inconclusive_"):return "inconclusive_uniform"
    return "error"
def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--candidate",type=Path)
    ap.add_argument("--baseline",type=Path,default=BASELINE)
    ap.add_argument("--output",type=Path,required=True)
    ap.add_argument("--inventory-only",action="store_true")
    ap.add_argument("--production",action="store_true",help="Prioritize auto/percent margins and nested normal blocks")
    ap.add_argument("--recover-static-html",action="store_true")
    ap.add_argument("--preflight-all",action="store_true",help="Fast native admission across all safe pairs; scores zero")
    ap.add_argument("--native-preflight",type=Path,help="Fresh exact Chromium/native replay of the fully admitted rows in a sealed preflight")
    ap.add_argument("--per-family",type=int,default=32)
    ap.add_argument("--jobs",type=int,default=3,choices=(1,2,3,4))
    args=ap.parse_args()
    if not 1<=args.per_family<=128:ap.error("per-family must be 1…128")
    pin=json.loads(SEALED.read_bytes());assert pin["denominator"]==40514 and pin["revision"]==wpt.REVISION
    previous=set(pin["verified_urls"]);assert len(previous)==628
    inv,blobs=catalog()
    classified,roster,quota=enroll(inv,blobs,args.per_family,args.production)
    rows=list(roster.values())
    if args.preflight_all or args.native_preflight:
        rows=[r for r in classified if r["admission"] in {"sampled","eligible_not_sampled"}]
        roster={r["url"]:r for r in rows}
    if args.native_preflight:
        preflight_report=json.loads(args.native_preflight.read_bytes())
        if preflight_report["revision"]!=wpt.REVISION or preflight_report["inventory_sha256"]!=v.PIN or preflight_report["candidate_sha256"]!=digest(args.candidate.resolve(strict=True)):
            raise ValueError("preflight proof not from this corpus and executable")
        intended_profile=PROFILE+["--recover-static-html"]*args.recover_static_html
        if preflight_report["sample_profile"]!=intended_profile:
            raise ValueError("preflight was from a different snapshot profile")
        proven={r["url"]:r for r in preflight_report["results"]
                if set(r["native_preflight"])=={"test","reference"} and all(s["status"]=="accepted" for s in r["native_preflight"].values())}
        keep=set(preflight_report["native_accepted_ids"])
        if keep!=proven.keys() or not keep<=roster.keys():raise ValueError("foreign preflight IDs")
        for ident in keep:
            if any(roster[ident][k]!=proven[ident][k] for k in ("test_sha256","reference_sha256","source_relative_href","operator")):
                raise ValueError("native preflight source identity drift")
        rows=[r for r in rows if r["url"] in keep]
        roster={r["url"]:r for r in rows}
    stats=collections.Counter(r["admission"] for r in classified)
    profile=PROFILE+["--recover-static-html"]*args.recover_static_html
    result_base={"revision":wpt.REVISION,"denominator":40514,"inventory_sha256":v.PIN,
                 "cohort":"normal_block_and_margins" if args.production else "float_clear_and_flow_root",
                 "classification":stats,"census_count":len(classified),"sample_count":len(rows),
                 "family_sample_quota":quota,"sample_profile":profile,"classified":classified}
    print(f"classified {len(classified)}, sampled {len(rows)}; {dict(stats)}",flush=True)
    if args.inventory_only:
        wpt.write_json(args.output,{**result_base,"results":rows});return
    baseline=args.baseline.resolve(strict=True);chrome=CHROME.resolve(strict=True)
    candidate=(args.candidate or baseline).resolve(strict=True)
    digest_before,digest_candidate,digest_chrome=map(digest,(baseline,candidate,chrome))
    if digest_before!=BASE_SHA or pin["native_sha256"]!=BASE_SHA or digest_chrome!=pin["chromium_sha256"] or digest_chrome!=v.CHROME_SHA:
        raise ValueError("prior executable pin disagrees")
    if args.preflight_all:
        with concurrent.futures.ThreadPoolExecutor(args.jobs) as workers:
            checks=list(workers.map(lambda row:preflight(row,blobs,candidate,profile),rows))
        accepted=[]
        for r,state in zip(rows,checks,strict=True):
            r["native_preflight"]=state
            if all(v["status"]=="accepted" for v in state.values()):accepted.append(r["url"])
        if digest(candidate)!=digest_candidate:raise ValueError("candidate changed during native preflight")
        wpt.write_json(args.output,{**result_base,"mode":"native_preflight_only_no_score","candidate_sha256":digest_candidate,
            "native_accepted_ids":sorted(accepted),"native_accepted_count":len(accepted),"results":rows})
        print(len(accepted),"both documents admitted; zero score",flush=True)
        return
    def run(row):
        reference=native(row,blobs,baseline,profile)
        chosen=reference if baseline==candidate else native(row,blobs,candidate,profile)
        return dict(row,baseline=reference,zig=chosen)
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as workers:
        rows=list(workers.map(run,rows))
    print("baseline native",collections.Counter(r["baseline"]["status"] for r in rows),
          "candidate native",collections.Counter(r["zig"]["status"] for r in rows),flush=True)
    chromium(rows,blobs,chrome)
    wins=set();old_wins=set()
    for row in rows:
        row["paired"]=pairing(row["zig"],row["chromium"])
        row["baseline_paired"]=pairing(row["baseline"],row["chromium"])
        if row["paired"]=="both_match_upstream_relationship":wins.add(row["url"])
        if row["baseline_paired"]=="both_match_upstream_relationship":old_wins.add(row["url"])
    if tuple(map(digest,(baseline,candidate,chrome)))!=(digest_before,digest_candidate,digest_chrome):raise ValueError("executable changed")
    report={**result_base,"candidate_sha256":digest_candidate,"baseline_sha256":digest_before,"chromium_sha256":digest_chrome,
            "verified_ids":sorted(wins),"lost_ids":sorted(old_wins-wins),"gained_vs_same_profile_v51_ids":sorted(wins-old_wins),
            "gained_vs_sealed_v51_ids":sorted(wins-previous),"prior_verified_ids_in_sample":sorted(previous&roster.keys()),
            "verified_by_family":collections.Counter(f for r in rows if r["url"] in wins for f in r["families"]),
            "chromium_outcomes":collections.Counter(r["chromium"]["status"] for r in rows),
            "baseline_outcomes":collections.Counter(r["baseline_paired"] for r in rows),
            "paired_outcomes":collections.Counter(r["paired"] for r in rows),"results":rows}
    wpt.write_json(args.output,report)
    print({k:report[k] for k in ("chromium_outcomes","baseline_outcomes","paired_outcomes","gained_vs_same_profile_v51_ids","lost_ids")},flush=True)
if __name__=="__main__":main()
