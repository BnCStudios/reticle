#!/usr/bin/env python3
"""Exact original script-free XHTML WPT pairing, with original MIME for each endpoint."""
from __future__ import annotations
import argparse,collections,concurrent.futures,gzip,hashlib,importlib.util,json,re,sys,subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import quote, urljoin, urlsplit
from xml.parsers import expat
HERE=Path(__file__).resolve().parent
SPEC=importlib.util.spec_from_file_location("static_v53",HERE/"all-static.py")
m=importlib.util.module_from_spec(SPEC);SPEC.loader.exec_module(m)
wpt=m.wpt
NS="http://www.w3.org/1999/xhtml"
XML="http://www.w3.org/XML/1998/namespace"
AHEM_CSS="/fonts/ahem.css"
AHEM_TTF="/fonts/Ahem.ttf"
AHEM_PINS={
    AHEM_CSS:("b278cc14c54af7f6a2d893c6453778bceb65a8ce","5d8b9526d7be573871022125d5ec44f4893e4d851c26ab3fb6df44219422111c","text/css"),
    AHEM_TTF:("4d4785a4123287a5ca08439a6230514de91df0e7","b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448","font/ttf"),
}
m.SEALED=m.ST/"goal-css53/release-css-progress.json"
FAMILY_LINK=b'href="/fonts/ahem.css"'
REGULAR="/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"
BOLD="/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"
BOLD_PIN="e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5"
AHEM_FLAGS=("--font-bold",BOLD,"--font-regular",REGULAR,"--wpt-ahem-css",str(m.SOURCE/AHEM_CSS[1:]),"--wpt-ahem-font",str(m.SOURCE/AHEM_TTF[1:]))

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
            if rel=="stylesheet":
                if href!=AHEM_CSS:raise Refusal("foreign_stylesheet")
            elif rel not in wpt.LINK_RELS or not href:
                raise Refusal("nonmetadata_link")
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
    elif wpt.safety(data):raise Refusal("unsafe_html_reference")
    return data

def enrollment(families,per_family,link_free_only=False):
    sys.path.insert(0,str(m.SOURCE/"tools"));import localpaths
    from manifest.sourcefile import SourceFile
    blobs=wpt.git_blobs(m.GIT);inv=m.helper.pin(m.INVENTORY,blobs)
    typ={r["path"]:r["type"] for r in inv["files"]}
    seen=collections.Counter(); admitted=[];counts=collections.Counter()
    for path in sorted(typ):
        if typ[path]!="reftest" or not XHT.search(path) or not any(path.startswith(p) for p in families):continue
        group="/".join(path.split("/")[:3]);seen[group]+=1
        try:
            if SPECIAL.search(path) or path+".headers" in blobs:raise Refusal("custom_resource_mime_or_headers")
            raw=wpt.verified_bytes(m.SOURCE/path,blobs[path]); refs=inspect_xhtml(raw)
            if len(refs)!=1:raise Refusal("not_one_original_reference")
            rel,href=refs[0]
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
            test_ahem=FAMILY_LINK in raw or b"href='/fonts/ahem.css'" in raw
            reference_ahem=FAMILY_LINK in ref_data or b"href='/fonts/ahem.css'" in ref_data
            if (test_ahem or reference_ahem)==link_free_only:continue
            kind,data=SourceFile(str(m.SOURCE),path,"/",hash=blobs[path][1],contents=raw).manifest_items()
            data=list(data)
            if kind!="reftest" or len(data)!=1 or data[0].url!="/"+path or data[0].to_json()[-1]:
                raise Refusal("nonordinary_original_variant")
            official=list(data[0].references);op="==" if rel=="match" else "!="
            if len(official)!=1 or wpt.source_path(official[0][0])!=ref or official[0][1]!=op:
                raise Refusal("wpt_manifest_reference_disagreement")
            counts["admissible"]+=1
            if sum(r["group"]==group for r in admitted)>=per_family:
                counts["admissible_not_sampled"]+=1;continue
            admitted.append(dict(url=data[0].url,group=group,test=path,reference=ref,operator=op,original_relative_href=href,
                   test_blob=blobs[path][1],reference_blob=blobs[ref][1],test_sha256=m.sha(raw),reference_sha256=m.sha(ref_data),
                   test_mime="application/xhtml+xml",reference_mime=ref_mime,test_ahem=test_ahem,reference_ahem=reference_ahem))
        except (Refusal,UnicodeDecodeError) as exc:counts[str(exc).splitlines()[0]]+=1
    return blobs,admitted,counts,seen

def native(exe,row,blobs,preflight):
    with TemporaryDirectory(prefix="v53-xhtml-native-") as name:
        pics=[]
        for side in ("test","reference"):
            args=PROFILE+("--static-xhtml",)*(row[side+"_mime"]=="application/xhtml+xml")
            raw=original(row,side,blobs)
            args+=AHEM_FLAGS
            pics.append(m.snapshot(exe,raw,args) if preflight else wpt.zig_pixels(exe,m.RASTER,raw,Path(name),side,native_args=args))
        if preflight:return dict(zip(("test","reference"),pics,strict=True))
        fail={side:s for side,s in zip(("test","reference"),pics,strict=True) if isinstance(s,dict)}
        if fail:return {"status":"native_refused","details":fail}
        faces={}
        for side in ("test","reference"):
            svg=(Path(name)/f"{side}.svg").read_text(encoding="utf-8")
            faces[side]=bool(re.search(r'href="#n[tu]3-',svg))
        return {**wpt.pair_status(*pics,row["operator"]),"uses_pinned_ahem_outlines":faces}

def chromium(candidate_rows,blobs):
    from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
    from threading import Thread
    from playwright.sync_api import Error, sync_playwright
    pages={}
    for route,(blob,pin,mime) in AHEM_PINS.items():
        raw=(m.SOURCE/route[1:]).read_bytes()
        # The main inventory helper intentionally enumerates css/ only.
        assert hashlib.sha1(b"blob "+str(len(raw)).encode()+b"\0"+raw).hexdigest()==blob
        assert m.sha(raw)==pin
        pages[route]=(raw,mime)
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_):pass
        def do_GET(self):
            route=pages.get(self.path)
            if route is None:self.send_error(404);return
            raw,mime=route
            self.send_response(200)
            self.send_header("Content-Type",mime if mime=="font/ttf" else mime+"; charset=UTF-8")
            for k,v in {"Content-Security-Policy":"default-src 'none'; style-src 'unsafe-inline' 'self'; font-src 'self'; base-uri 'none'; form-action 'none'","X-Content-Type-Options":"nosniff","Cache-Control":"no-store","Content-Length":str(len(raw))}.items():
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
                    original_routes={origin+url for url in urls}
                    use_link=r["test_ahem"] or r["reference_ahem"]
                    required=original_routes|({origin+AHEM_CSS} if use_link else set())
                    allow=required|({origin+AHEM_TTF} if use_link else set());seen=[];denied=[]
                    ctx=browser.new_context(viewport={"width":wpt.WIDTH,"height":wpt.HEIGHT},java_script_enabled=False,device_scale_factor=1,service_workers="block")
                    def route(x):
                        if x.request.method=="GET" and x.request.url in allow:seen.append(x.request.url);x.continue_()
                        else:denied.append((x.request.method,x.request.url));x.abort()
                    ctx.route("**/*",route);screens=[]; witnessed={}; failed=[]
                    ctx.on("response",lambda response: witnessed.__setitem__(response.url,
                        (response.status,response.headers.get("content-type"))))
                    ctx.on("requestfailed",lambda request: failed.append(request.url))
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
                        if denied or not required<=set(seen)<=allow or any(seen.count(u)!=1 for u in original_routes):
                            raise Refusal("outside_original_routes")
                        css_ok=witnessed.get(origin+AHEM_CSS)==(200,"text/css; charset=UTF-8")
                        font_requested=origin+AHEM_TTF in seen
                        font_ok=not font_requested or witnessed.get(origin+AHEM_TTF)==(200,"font/ttf")
                        if (css_ok != use_link) or not font_ok or failed:
                            raise Refusal("missing_or_failed_pinned_resource_response")
                        r["chromium"]={**wpt.pair_status(*screens,r["operator"]),"original_endpoint_mime":True,
                                       "requested_only_original_and_pinned_resources":True,
                                       "pinned_stylesheet_response_verified":css_ok,
                                       "font_actually_requested":font_requested}
                    except (Refusal,Error,OSError,ValueError) as e:
                        r["chromium"]={"status":"error","error":str(e)[:180],"denied":denied}
                    finally:
                        ctx.close()
                        for url in urls:pages.pop(url,None)
            finally:browser.close()
    finally:server.shutdown();server.server_close();worker.join()

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--candidate",type=Path)
    ap.add_argument("--output",type=Path,required=True)
    ap.add_argument("--inventory-only",action="store_true")
    ap.add_argument("--link-free-only",action="store_true")
    ap.add_argument("--per-family",type=int,default=32,help="Maximum per CSS subdirectory")
    ap.add_argument("--family",action="append",help="Literal path prefix (defaults CSS2 floats/flow/box)")
    ap.add_argument("--jobs",type=int,default=3,choices=(1,2,3))
    ap.add_argument("--retain-report",type=Path,help="Freshly replay only exact IDs already credited in an earlier XHTML proof")
    ap.add_argument("--skip-replayed",type=Path,help="Find original unrun IDs beyond a previous sample, on its same binary")
    args=ap.parse_args()
    for route,(_,pin,_) in AHEM_PINS.items():
        assert m.digest(m.SOURCE/route[1:])==pin
    assert m.digest(Path(BOLD))==BOLD_PIN
    assert m.digest(Path(REGULAR))=="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
    families=args.family or ["css/CSS2/floats","css/CSS2/normal-flow/","css/CSS2/box-","css/CSS2/margin-padding-clear/"]
    if any(not f.startswith("css/") or ".." in f for f in families) or not 1<=args.per_family<=4096:
        ap.error("bad family prefix or cap")
    blobs,rows,census,discovered=enrollment(families,args.per_family,args.link_free_only)
    print("XHTML census",census,"sampled",len(rows),flush=True)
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
        earlier=json.loads(carry.read_bytes())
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
    print("Native admitted for full comparison",len(ready),flush=True)
    if ready:chromium(ready,blobs)
    new=[]
    verified_by_resource=collections.defaultdict(list)
    for row in ready:
        n,c=row["native"],row["chromium"]
        if n["status"]==c["status"]=="pass":
            if c["font_actually_requested"]:
                resource="stylesheet_and_font_requested"
            elif not any(n["uses_pinned_ahem_outlines"].values()):
                resource="stylesheet_only_face_unused" if c["pinned_stylesheet_response_verified"] else "no_external_resources"
            else:
                row["disposition"]="both_pass_but_native_uses_unrequested_face"
                continue
            row["disposition"]="both_match_upstream_relationship"
            row["resource_evidence"]=resource
            new.append(row["url"])
            verified_by_resource[resource].append(row["url"])
        else:row["disposition"]="native_"+n["status"]+":chromium_"+c["status"]
    if m.digest(exe)!=binary:raise ValueError("candidate executable changed")
    result.update(native_sha256=binary,chromium_sha256=m.helper.CHROME_SHA,original_mimes=True, resource_pins=AHEM_PINS,
                   native_profiles={"application/xhtml+xml":[*PROFILE,"--static-xhtml"],"text/html":PROFILE},
                   results=rows,dispositions=collections.Counter(r["disposition"] for r in rows),
                   fresh_two_engine_comparisons=len(ready),new_verified_ids=sorted(new),
                   verified_by_resource={r:sorted(ids) for r,ids in verified_by_resource.items()},
                   host_bold_pin=BOLD_PIN,link_free_profile=args.link_free_only)
    wpt.write_json(args.output,result)
    print(result["dispositions"],flush=True)
if __name__=="__main__":main()
