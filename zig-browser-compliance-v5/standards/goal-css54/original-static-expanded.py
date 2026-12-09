#!/usr/bin/env python3
"""Full original static HTML/XHTML reftest census with comment-aware admission and exact endpoint MIME."""
from __future__ import annotations
import argparse,collections,concurrent.futures,gzip,importlib.util,json,re,sys,subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import quote, urljoin, urlsplit
from xml.parsers import expat
HERE=Path(__file__).resolve().parent
SPEC=importlib.util.spec_from_file_location("static_v53",HERE/"all-static.py")
m=importlib.util.module_from_spec(SPEC);SPEC.loader.exec_module(m)
wpt=m.wpt
wpt.css_references_network=m.helper.safe_css_comments
m.SEALED=m.ST/"goal-css53/release-css-progress.json"
NS="http://www.w3.org/1999/xhtml"
XML="http://www.w3.org/XML/1998/namespace"
XHT=re.compile(r"\.(?:xht|xhtml)$",re.I)
HT=re.compile(r"\.html?$",re.I)
SPECIAL=re.compile(r"(?:^|[/.])(?:headers|sub|https|serviceworker|tentative)(?:[./]|$)",re.I)
PROFILE=m.PROFILE["standards"]
KNOWN_DTDS={
 "-//W3C//DTD XHTML 1.0 Strict//EN":"http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd",
 "-//W3C//DTD XHTML 1.0 Transitional//EN":"http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd",
 "-//W3C//DTD XHTML 1.0 Frameset//EN":"http://www.w3.org/TR/xhtml1/DTD/xhtml1-frameset.dtd",
 "-//W3C//DTD XHTML 1.1//EN":"http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd",
}
class Refusal(ValueError):pass
def tokens(name):
    n=name.split("|",1)
    return (n[0],n[1]) if len(n)==2 else ("",name)

def inspect_xhtml(raw):
    if len(raw)>wpt.MAX_SOURCE or b"\0" in raw:raise Refusal("source_limits")
    raw.decode("utf-8","strict")
    xp=expat.ParserCreate(namespace_separator="|")
    xp.SetParamEntityParsing(expat.XML_PARAM_ENTITY_PARSING_NEVER)
    seen=[];contexts=[];style_buffer=[];refs=[]
    def deny(*_):raise Refusal("external_xml_or_processing_instruction")
    def xml_decl(version,encoding,standalone):
        if version!="1.0" or (encoding and encoding.lower() not in {"utf-8","utf8"}):raise Refusal("unsupported_xml_declaration")
    def doctype(name,system,public,subset):
        if subset or name!="html":raise Refusal("nonstock_xml_doctype")
        if system is None and public is None:return
        if public not in KNOWN_DTDS or KNOWN_DTDS[public]!=system:raise Refusal("nonstock_xml_doctype")
    def start(name,attrs):
        ns,tag=tokens(name)
        if ns!=NS or tag not in wpt.SAFE_TAGS:raise Refusal("nonclosed_xhtml_element")
        if not seen and tag!="html":raise Refusal("nonhtml_xml_root")
        if len(contexts)>=64:raise Refusal("xml_depth_limit")
        if contexts and contexts[-1]=="style":raise Refusal("markup_inside_css")
        seen.append(tag);contexts.append(tag)
        for k, val in attrs.items():
            uri,local=tokens(k)
            if uri==XML and local=="lang":continue
            if uri or (local not in wpt.SAFE_ATTRS and not local.startswith(("data-","aria-"))):
                raise Refusal("nonclosed_xml_attribute")
            if local=="href" and tag!="link":raise Refusal("navigable_xml_markup")
            if local=="style" and helper_css_network(val):raise Refusal("external_or_complex_css")
        if tag=="link":
            rel=attrs.get("rel","").lower();href=attrs.get("href")
            if rel not in wpt.LINK_RELS or not href:raise Refusal("nonmetadata_link")
            if rel in {"match","mismatch"}:refs.append((rel,href))
        if tag=="meta":
            if attrs.get("name","").lower() in {"referrer","viewport","color-scheme"} or attrs.get("charset","utf-8").lower() not in {"utf-8","utf8"}:
                raise Refusal("custom_xml_environment")
    def end(name):
        tag=contexts.pop()
        if tag=="style":
            if helper_css_network("".join(style_buffer)):raise Refusal("external_or_complex_css")
            style_buffer.clear()
    def text(data):
        if contexts and contexts[-1]=="style":style_buffer.append(data)
    xp.XmlDeclHandler=xml_decl;xp.StartDoctypeDeclHandler=doctype
    xp.ExternalEntityRefHandler=deny;xp.EntityDeclHandler=deny;xp.UnparsedEntityDeclHandler=deny
    xp.ProcessingInstructionHandler=deny;xp.StartElementHandler=start;xp.EndElementHandler=end;xp.CharacterDataHandler=text
    try:xp.Parse(raw,True)
    except expat.ExpatError as exc:raise Refusal("xml_parse_failed") from exc
    if not seen or contexts:raise Refusal("missing_closed_xhtml")
    return refs

helper_css_network=m.helper.safe_css_comments
def original(row,side,blobs):
    path=row[side];data=wpt.verified_bytes(m.SOURCE/path,blobs[path])
    assert blobs[path][1]==row[side+"_blob"] and m.sha(data)==row[side+"_sha256"]
    # Repeat route safety immediately before live exposure.
    if row[side+"_mime"]=="application/xhtml+xml":inspect_xhtml(data)
    elif wpt.safety(data):raise Refusal("unsafe_html_endpoint")
    return data

def enrollment(families,per_family):
    sys.path.insert(0,str(m.SOURCE/"tools"));import localpaths
    from manifest.sourcefile import SourceFile
    blobs=wpt.git_blobs(m.GIT);inv=m.helper.pin(m.INVENTORY,blobs)
    typ={r["path"]:r["type"] for r in inv["files"]}
    seen=collections.Counter(); admitted=[];counts=collections.Counter()
    for path in sorted(typ):
        if typ[path]!="reftest" or not (XHT.search(path) or HT.search(path)) or not any(path.startswith(p) for p in families):continue
        group="/".join(path.split("/")[:3]);seen[group]+=1
        try:
            if SPECIAL.search(path) or path+".headers" in blobs:raise Refusal("custom_resource_mime_or_headers")
            raw=wpt.verified_bytes(m.SOURCE/path,blobs[path])
            test_mime="application/xhtml+xml" if XHT.search(path) else "text/html"
            if test_mime=="application/xhtml+xml":
                declared=inspect_xhtml(raw)
            elif (refusal:=wpt.safety(raw)) is not None:
                raise Refusal("test_"+refusal)
            else:
                declared=None
            kind,data=SourceFile(str(m.SOURCE),path,"/",hash=blobs[path][1],contents=raw).manifest_items()
            data=list(data)
            if kind!="reftest" or len(data)!=1 or data[0].url!="/"+path or data[0].to_json()[-1]:
                raise Refusal("nonordinary_original_variant")
            official=list(data[0].references)
            if len(official)!=1:raise Refusal("not_one_original_reference")
            href,op=official[0]
            if op not in {"==","!="}:raise Refusal("nonstandard_relationship")
            if declared is not None:
                if len(declared)!=1:raise Refusal("not_one_original_reference")
                rel,href=declared[0]
                if op!=("==" if rel=="match" else "!="):raise Refusal("wpt_manifest_reference_disagreement")
            if urlsplit(href).scheme or urlsplit(href).netloc or urlsplit(href).query or urlsplit(href).fragment:
                raise Refusal("nonlocal_xml_reference")
            ref=wpt.source_path(urljoin("/"+path,href))
            if typ.get(ref)!="support" or ref==path:raise Refusal("nonleaf_xml_reference")
            if SPECIAL.search(ref) or ref+".headers" in blobs:raise Refusal("custom_reference_mime_or_headers")
            ref_data=wpt.verified_bytes(m.SOURCE/ref,blobs[ref])
            if XHT.search(ref):inspect_xhtml(ref_data);ref_mime="application/xhtml+xml"
            elif HT.search(ref):
                if (refusal:=wpt.safety(ref_data)) is not None:raise Refusal("reference_"+refusal)
                ref_mime="text/html"
            else:raise Refusal("unsupported_reference_mime")
            if wpt.source_path(official[0][0])!=ref:
                raise Refusal("wpt_manifest_reference_disagreement")
            counts["admissible"]+=1
            if sum(r["group"]==group for r in admitted)>=per_family:
                counts["admissible_not_sampled"]+=1;continue
            admitted.append(dict(url=data[0].url,group=group,test=path,reference=ref,operator=op,original_relative_href=href,
                   test_blob=blobs[path][1],reference_blob=blobs[ref][1],test_sha256=m.sha(raw),reference_sha256=m.sha(ref_data),
                   test_mime=test_mime,reference_mime=ref_mime))
        except (Refusal,UnicodeDecodeError) as exc:counts[str(exc).splitlines()[0]]+=1
    return blobs,admitted,counts,seen

def native(exe,row,blobs,preflight):
    with TemporaryDirectory(prefix="v53-xhtml-native-") as name:
        pics=[]
        for side in ("test","reference"):
            profile_suffix = ("--static-xhtml",) if row[side+"_mime"]=="application/xhtml+xml" else (
                ("--recover-static-html",) if row.get("recovered_html") else ())
            args=PROFILE+profile_suffix
            raw=original(row,side,blobs)
            pics.append(m.snapshot(exe,raw,args) if preflight else wpt.zig_pixels(exe,m.RASTER,raw,Path(name),side,native_args=args))
        if preflight:return dict(zip(("test","reference"),pics,strict=True))
        fail={side:s for side,s in zip(("test","reference"),pics,strict=True) if isinstance(s,dict)}
        return {"status":"native_refused","details":fail} if fail else wpt.pair_status(*pics,row["operator"])

def chromium(candidate_rows,blobs):
    from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
    from threading import Thread
    from playwright.sync_api import Error, sync_playwright
    pages={}
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_):pass
        def do_GET(self):
            route=pages.get(self.path)
            if route is None:self.send_error(404);return
            raw,mime=route
            self.send_response(200)
            self.send_header("Content-Type",mime+"; charset=UTF-8")
            for k,v in {"Content-Security-Policy":wpt.CSP,"X-Content-Type-Options":"nosniff","Cache-Control":"no-store","Content-Length":str(len(raw))}.items():
                self.send_header(k,v)
            self.end_headers();self.wfile.write(raw)
    server=ThreadingHTTPServer(("127.0.0.1",0),Handler)
    worker=Thread(target=server.serve_forever,daemon=True);worker.start()
    origin=f"http://127.0.0.1:{server.server_port}"
    try:
        with sync_playwright() as pw,TemporaryDirectory(prefix="v53-xhtml-reference-") as d:
            browser=pw.chromium.launch(executable_path=str(m.CHROME),headless=True,chromium_sandbox=True,
                args=["--disable-background-networking","--disable-sync","--no-first-run","--no-default-browser-check",
                      "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
            try:
                for r in candidate_rows:
                    urls={"/"+quote(r[s],safe="/"):s for s in ("test","reference")}
                    for path,side in urls.items():pages[path]=(original(r,side,blobs),r[side+"_mime"])
                    allow={origin+url for url in urls};seen=[];denied=[]
                    ctx=browser.new_context(viewport={"width":wpt.WIDTH,"height":wpt.HEIGHT},java_script_enabled=False,device_scale_factor=1,service_workers="block")
                    def route(x):
                        if x.request.method=="GET" and x.request.url in allow:seen.append(x.request.url);x.continue_()
                        else:denied.append((x.request.method,x.request.url));x.abort()
                    ctx.route("**/*",route);screens=[]
                    try:
                        for i,(url,side) in enumerate(urls.items()):
                            mime=r[side+"_mime"]; page=ctx.new_page(); response=page.goto(origin+url,wait_until="load",timeout=8000)
                            if response is None or not response.ok or page.url!=origin+url or response.headers.get("content-type")!=mime+"; charset=UTF-8":
                                raise Refusal("incorrect_live_mime")
                            # Chromium's XML error document can have real pixels,
                            # so explicitly reject a parsererror or wrong shell.
                            if page.locator("parsererror").count()!=0 or page.locator("html").count()!=1:
                                raise Refusal("reference_xml_error")
                            pin=Path(d)/f"side{i}.png";page.screenshot(path=pin,timeout=8000);page.close()
                            screens.append(wpt.pixels(pin))
                        if denied or len(seen)!=2 or set(seen)!=allow:raise Refusal("outside_original_routes")
                        r["chromium"]={**wpt.pair_status(*screens,r["operator"]),"original_endpoint_mime":True,"requested_only_original_pair":True}
                    except (Refusal,Error,OSError,ValueError) as e:
                        r["chromium"]={"status":"error","error":str(e)[:180],"denied":denied}
                    finally:
                        ctx.close()
                        for url in urls:pages.pop(url,None)
            finally:browser.close()
    finally:server.shutdown();server.server_close();worker.join()

def read_report(path):
    return json.loads(gzip.decompress(path.read_bytes()) if path.suffix==".gz" else path.read_bytes())


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--candidate",type=Path)
    ap.add_argument("--output",type=Path,required=True)
    ap.add_argument("--inventory-only",action="store_true")
    ap.add_argument("--new-admission-only",action="store_true",help="Exclude the legacy sealed 4,716 and previously tried XHTML IDs")
    ap.add_argument("--per-family",type=int,default=32,help="Maximum per CSS subdirectory")
    ap.add_argument("--family",action="append",help="Literal path prefix (defaults CSS2 floats/flow/box)")
    ap.add_argument("--jobs",type=int,default=3,choices=(1,2,3))
    ap.add_argument("--retain-report",type=Path,help="Freshly replay only exact IDs already credited in an earlier XHTML proof")
    ap.add_argument("--skip-replayed",type=Path,help="Find original unrun IDs beyond a previous sample, on its same binary")
    ap.add_argument("--recover-after",type=Path,help="Use the recovered HTML profile for exact legacy parse refusals from this expanded report")
    args=ap.parse_args()
    families=args.family or ["css/CSS2/floats","css/CSS2/normal-flow/","css/CSS2/box-","css/CSS2/margin-padding-clear/"]
    if any(not f.startswith("css/") or ".." in f for f in families) or not 1<=args.per_family<=4096:
        ap.error("bad family prefix or cap")
    blobs,rows,census,discovered=enrollment(families,args.per_family)
    if args.new_admission_only:
        old_html={r["url"] for r in m.helper.pin(m.INVENTORY,blobs)["eligible"]}
        old_xhtml=set()
        for leaf in ("xhtml-css2-final.json.gz", "xhtml-other.json.gz"):
            with gzip.open(m.ST/"goal-css53"/leaf,"rt") as prior:
                old_xhtml.update(r["url"] for r in json.load(prior)["results"])
        legacy=old_html|old_xhtml
        census["excluded_already_enrolled"]=sum(r["url"] in legacy for r in rows)
        rows=[r for r in rows if r["url"] not in legacy]
    if args.recover_after:
        if args.new_admission_only:
            ap.error("--recover-after selects refusals from both legacy and expanded enrolments")
        with gzip.open(m.ST/"goal-css53/static-preflight.json.gz","rt") as fp:
            old_preflight=json.load(fp)
        expanded=read_report(args.recover_after)
        for prior in (old_preflight,expanded):
            assert prior["revision"]==wpt.REVISION and prior["denominator"]==40514
            assert prior["inventory_sha256"]==m.helper.PIN and prior["chromium_sha256"]==m.helper.CHROME_SHA
        refused={"unsupported:"+tag for tag in ("UnclosedElement","UnsupportedEndTag","UnsupportedElement",
            "UnsupportedComment","ElementOutsideRoot","NoRootElement","UnexpectedEndTag","MismatchedEndTag")}
        old_document_outcomes=old_preflight["document_outcomes"]
        expanded_by_url={r["url"]:r for r in expanded["results"]}
        def markup_blocked(r):
            legacy=expanded_by_url.get(r["url"])
            for side in ("test","reference"):
                if r[side+"_mime"]!="text/html":continue
                if legacy:
                    reason=legacy.get("preflight",{}).get(side)
                    assert r[side+"_sha256"]==legacy[side+"_sha256"]
                else:
                    state=old_document_outcomes.get(r[side])
                    if not state:continue
                    assert r[side+"_sha256"]==state["sha256"]
                    reason=state["standards"]
                if reason in refused:return True
            return False
        rows=[{**r,"recovered_html":True} for r in rows if markup_blocked(r)]
    print("Expanded HTML/XHTML census",census,"sampled",len(rows),flush=True)
    result={"revision":wpt.REVISION,"denominator":40514,"inventory_sha256":m.helper.PIN,"scope_prefixes":families,
            "census":census,"tagged_files_by_subfamily":discovered,"sample_count":len(rows),"results":rows}
    if args.retain_report and args.skip_replayed:ap.error("choose at most one prior report")
    if args.inventory_only:
        wpt.write_json(args.output,result);return
    exe=args.candidate.resolve(strict=True);binary=m.digest(exe)
    if m.digest(m.CHROME)!=m.helper.CHROME_SHA:raise ValueError("reference pin changed")
    prior=json.loads(m.SEALED.read_bytes()); old_ids=set(prior["verified_urls"])
    assert prior["revision"]==wpt.REVISION and prior["denominator"]==40514
    carry = args.retain_report or args.skip_replayed
    if carry:
        earlier=read_report(carry)
        if earlier["revision"]!=wpt.REVISION or earlier["denominator"]!=40514 or earlier["inventory_sha256"]!=m.helper.PIN or earlier["chromium_sha256"]!=m.helper.CHROME_SHA:
            raise ValueError("different XHTML evidence pin")
        before={r["url"]:r for r in earlier["results"]}
        criteria=set(earlier["new_verified_ids"]) if args.retain_report else set(before)
        for row in rows:
            if row["url"] in criteria and any(before[row["url"]][k]!=row[k] for k in ("test_sha256","reference_sha256","original_relative_href","operator","test_mime","reference_mime")):
                raise ValueError("earlier proof source changed")
        if args.retain_report:
            current={r["url"]:r for r in rows}
            if not criteria<=current.keys():raise ValueError("chosen census no longer includes earlier exact IDs")
            rows=[r for r in rows if r["url"] in criteria]
        elif args.skip_replayed:
            if earlier["native_sha256"]!=binary:raise ValueError("can't skip previous trials on a different binary")
            rows=[r for r in rows if r["url"] not in criteria]
        result.update(carried_report_sha256=m.digest(carry),earlier_ids_in_proof=len(criteria),sample_count=len(rows))
    # Never score prior IDs as new and preserve all refusals before filtering.
    def run(row):
        tries=native(exe,row,blobs,True)
        if row["url"] in old_ids:return {**row,"preflight":tries,"disposition":"prior"}
        if any(value!="admitted" for value in tries.values()):return {**row,"preflight":tries,"disposition":"native_preflight_refused"}
        try:out=native(exe,row,blobs,False)
        except (KeyError,ValueError,subprocess.SubprocessError,OSError) as exc:out={"status":"error","error":type(exc).__name__}
        return {**row,"preflight":tries,"native":out,"disposition":"ready"}
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        rows=list(pool.map(run,rows))
    ready=[r for r in rows if r["disposition"]=="ready"]
    if ready:chromium(ready,blobs)
    new=[]
    for row in ready:
        if row["native"]["status"]==row["chromium"]["status"]=="pass":
            row["disposition"]="both_match_upstream_relationship";new.append(row["url"])
        else:row["disposition"]="native_"+row["native"]["status"]+":chromium_"+row["chromium"]["status"]
    if m.digest(exe)!=binary:raise ValueError("candidate executable changed")
    result.update(native_sha256=binary,chromium_sha256=m.helper.CHROME_SHA,original_mimes=True,
                   native_profiles={"application/xhtml+xml":[*PROFILE,"--static-xhtml"],"text/html":[*PROFILE,*(["--recover-static-html"] if args.recover_after else [])]},
                   results=rows,dispositions=collections.Counter(r["disposition"] for r in rows),
                   fresh_two_engine_comparisons=len(ready),new_verified_ids=sorted(new))
    wpt.write_json(args.output,result)
    print(result["dispositions"],flush=True)
if __name__=="__main__":main()
