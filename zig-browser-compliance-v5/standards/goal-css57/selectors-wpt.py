#!/usr/bin/env python3
"""Pinned untouched HTML/XHTML CSS reftests, with explicitly bounded fixture admission."""
import argparse,functools,gzip,importlib.util,hashlib,json,re,subprocess,sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from types import SimpleNamespace
from xml.parsers import expat
from urllib.parse import urlsplit

CATALOG_SHA256="fd4e6ca1cd685ad810518939ef692b6a42c76d610357a0aa8ceecd08bc22dbec"

NS="http://www.w3.org/1999/xhtml"
XML="http://www.w3.org/XML/1998/namespace"
AHEM_CSS="/fonts/ahem.css"
AHEM_TTF="/fonts/Ahem.ttf"
AHEM_PINS={
    AHEM_CSS:("b278cc14c54af7f6a2d893c6453778bceb65a8ce","5d8b9526d7be573871022125d5ec44f4893e4d851c26ab3fb6df44219422111c","text/css"),
    AHEM_TTF:("4d4785a4123287a5ca08439a6230514de91df0e7","b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448","font/ttf"),
}
REGULAR="/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"

XHT=re.compile(r"\.(?:xht|xhtml)$",re.I)
HT=re.compile(r"\.html?$",re.I)
SPECIAL=re.compile(r"(?:^|[/.])(?:headers|sub|https|serviceworker|tentative)(?:[./]|$)",re.I)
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

def inspect_xhtml(raw,wpt,helper_css_network):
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


def load_helpers(root):
    roots=[*Path(__file__).resolve().parents,root]
    source=next((r for r in roots if (r/"zig-browser-compliance-v5/standards/goal-css45/values-reftests.py").is_file()))
    spec=importlib.util.spec_from_file_location("stock_values",source/"zig-browser-compliance-v5/standards/goal-css45/values-reftests.py")
    helper=importlib.util.module_from_spec(spec);spec.loader.exec_module(helper)
    wpt=helper.wpt
    archive=root/"wpt-css-corpus-v12"/("wpt-"+wpt.REVISION)
    sha=lambda raw:hashlib.sha256(raw).hexdigest()
    def snapshot(exe,raw,profile):
        try:
            p=subprocess.run([str(exe),"snapshot","--viewport",str(wpt.WIDTH),str(wpt.HEIGHT),*profile],input=raw,capture_output=True,timeout=7)
            if p.returncode==0:
                css=json.loads(p.stdout).get("svg","")
                if not isinstance(css,str) or len(css)<10 or len(css)>4_000_000:return "error:missing_or_oversize_svg"
                return "admitted"
            error=p.stderr.decode(errors="replace")
            tag=re.search(r"zig-styled-browser:\s+([A-Za-z0-9_]+)",error)
            if p.returncode==1 and tag and not p.stdout:
                inner=re.search(r"normalized rule \d+, byte \d+: (\w+)",error)
                return "unsupported:"+tag[1]+(":"+inner[1] if inner else "")
            return "error:exit_"+str(p.returncode)
        except (ValueError,OSError,subprocess.SubprocessError) as e:return "error:"+type(e).__name__
    m=SimpleNamespace(SOURCE=archive,GIT=root/"chromium-reference-local/wpt-official-v7/source",
         CHROME=next((root/"chromium-reference-local/browsers").rglob("chrome-headless-shell-linux64/chrome-headless-shell")),
         INVENTORY=root/"wide-conformance-v16/css-inventory-v15.json",RASTER=Path("/usr/bin/inkscape"),helper=helper,
         sha=sha,digest=lambda path:sha(path.read_bytes()),PROFILE={"default":(),"standards":("--certify-static","--standards-body-flow")},snapshot=snapshot)
    return SimpleNamespace(m=m,wpt=wpt,SPECIAL=SPECIAL,Refusal=Refusal,XHT=XHT,HT=HT,REGULAR=REGULAR,AHEM_CSS=AHEM_CSS,AHEM_TTF=AHEM_TTF,
         AHEM_PINS=AHEM_PINS,AHEM_FLAGS=("--font-regular",REGULAR,"--wpt-ahem-css",str(archive/AHEM_CSS[1:]),"--wpt-ahem-font",str(archive/AHEM_TTF[1:])),
         inspect_xhtml=lambda raw:inspect_xhtml(raw,wpt,helper.safe_css_comments))

def build_catalog(x,root):
    m=x.m; w=x.wpt
    blobs=w.git_blobs(m.GIT);inv=m.helper.pin(m.INVENTORY,blobs)
    kinds={r["path"]:r["type"] for r in inv["files"]}
    picks={p:v for p,v in blobs.items() if kinds[p]=="reftest"}
    _,_,variants,errors,official=w.load_catalog(m.SOURCE,picks)
    assert not errors and variants["reftest"]==len(official)==26553, (errors,variants,len(official))
    counts=Counter()
    class StaticHTML(w.StaticHTML):
        def handle_starttag(self, tag, attrs):
            # Permit the exact pinned Ahem stylesheet; runtime and HTTP both bind bytes.
            if tag=="link" and dict(attrs).get("rel","").lower()=="stylesheet":
                if len(attrs)!=len(dict(attrs)) or set(dict(attrs))-{"href","rel","type","media"} or dict(attrs).get("href")!=x.AHEM_CSS:
                    self.deny("foreign_stylesheet")
                else:self.ahem=True
                return
            super().handle_starttag(tag,attrs)
    w.css_references_network=m.helper.safe_css_comments

    @functools.cache
    def endpoint(p):
        if x.SPECIAL.search(p) or p+".headers" in blobs:raise x.Refusal("custom_env_or_headers")
        raw=w.verified_bytes(m.SOURCE/p,blobs[p])
        if x.XHT.search(p):
            x.inspect_xhtml(raw)
            return m.sha(raw),"application/xhtml+xml",bool(re.search(rb"<link\b[^>]*\bhref\s*=\s*(['\"])/fonts/ahem.css\1",raw,re.I))
        if not x.HT.search(p):raise x.Refusal("unsupported_mime")
        if len(raw)>w.MAX_SOURCE or b"\0" in raw:raise x.Refusal("source_limits")
        q=StaticHTML();q.ahem=False
        try:q.feed(raw.decode("utf-8"));q.close()
        except (ValueError,UnicodeError,AssertionError) as e:raise x.Refusal("html_parse_failed") from e
        if q.rejected:raise x.Refusal(q.rejected)
        return m.sha(raw),"text/html",q.ahem
    rows=[]
    for r in official:
        p=r["path"]
        try:
            if w.source_path(r["url"])!=p or r["url"]!="/"+p:
                raise x.Refusal("nonordinary_test_variant")
            if len(r["refs"])!=1 or r["extras"]:
                raise x.Refusal("multiple_refs_or_custom_metadata")
            ref_url,op=r["refs"][0];ref=w.source_path(ref_url)
            if not ref or ref==p or kinds.get(ref)!="support" or op!="==":
                raise x.Refusal("nonleaf_or_nonmatch")
            t,tt,ta=endpoint(p); a,rt,ra=endpoint(ref)
        except x.Refusal as exc:counts[str(exc)]+=1;continue
        rows.append(dict(url=r["url"],group="/".join(p.split("/")[:2]),test=p,reference=ref,operator=op,test_sha256=t,reference_sha256=a,test_blob=blobs[p][1],reference_blob=blobs[ref][1],test_mime=tt,reference_mime=rt,test_ahem=ta,reference_ahem=ra))
    assert len(rows)==len({r["url"] for r in rows})
    assert len(official)==len(rows)+sum(counts.values())
    return blobs,rows,counts

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--workspace",required=True,type=Path)
    p.add_argument("--prior",type=Path)
    p.add_argument("--native",type=Path)
    p.add_argument("--output",required=True,type=Path)
    p.add_argument("--catalog",type=Path)
    p.add_argument("--retain",type=Path,help="Replay earlier winning rows (same original sources), no new discovery")
    p.add_argument("--jobs",type=int,default=3,choices=range(1,7))
    p.add_argument("--include-plain",action="store_true")
    p.add_argument("--font-plain",action="store_true",help="Use pinned host Noto Sans across plain static documents")
    p.add_argument("--batch",action="store_true")
    a=p.parse_args();x=load_helpers(a.workspace);m=x.m;w=x.wpt
    # Build one archive-bound corpus, reusable when its bytes are compared again at runtime.
    if a.catalog:
        raw=a.catalog.read_bytes();assert m.sha(raw)==CATALOG_SHA256
        z=json.loads(raw);assert z["revision"]==w.REVISION and z["inventory_sha256"]==m.helper.PIN
        blobs=w.git_blobs(m.GIT);rows=z["results"];counts=z["refusals"]
    else:
        blobs,rows,counts=build_catalog(x,a.workspace)
    report=dict(revision=w.REVISION,denominator=40514,inventory_sha256=m.helper.PIN,exclusive_static_equal_leaf_census=len(rows),refusals=counts)
    print(report,flush=True)
    if not a.native:
        w.write_json(a.output,{**report,"results":rows});return
    assert a.prior
    prior=json.loads(a.prior.read_bytes())
    assert prior["revision"]==w.REVISION and prior["denominator"]==40514
    report["prior_sha256"]=m.digest(a.prior)
    report["profile_plain_noto"]=a.font_plain
    report["inkscape_mode"]="batch-action" if a.batch else "single-export"
    seen=set(prior["verified_urls"]);assert len(seen)==len(prior["verified_urls"])
    retain=set()
    if a.retain:
        prev=json.loads(gzip.decompress(a.retain.read_bytes()) if a.retain.suffix==".gz" else a.retain.read_bytes());assert prev["revision"]==w.REVISION and prev["inventory_sha256"]==m.helper.PIN
        retain=set(prev["new_verified_ids"])
        before={r["url"]:r for r in prev["results"]}
        for r in rows:
            if r["url"] in retain:
                assert all(v==before[r["url"]][k] for k,v in r.items())
        assert retain<={r["url"] for r in rows}
    selected=[r for r in rows if ((r["url"] in retain) if a.retain else (r["url"] not in seen and (a.include_plain or r["test_ahem"] or r["reference_ahem"])))]
    affected=re.compile(rb":(?:has|is|where|not|nth-(?:last-)?child|lang|dir)\(|:empty\b",re.I)
    selected=[r for r in selected if r["test"].startswith(("css/selectors/","css/CSS2/selectors/")) or any(affected.search((m.SOURCE/r[side]).read_bytes()) for side in ("test","reference"))]
    exe=a.native.resolve(strict=True);native_sha=m.digest(exe);assert m.digest(m.CHROME)==m.helper.CHROME_SHA
    for route,(blob,pin,_) in x.AHEM_PINS.items():
        raw=(m.SOURCE/route[1:]).read_bytes()
        assert hashlib.sha1(b"blob "+str(len(raw)).encode()+b"\0"+raw).hexdigest()==blob and m.sha(raw)==pin
    assert m.digest(Path(x.REGULAR))=="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
    bold="/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"
    assert m.digest(Path(bold))=="e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5"
    extra=("--font-regular",x.REGULAR,"--font-bold",bold) if a.font_plain else ()
    if a.retain:assert a.font_plain==bool(prev.get("profile_plain_noto"))
    def original(r,side):
        path=r[side];data=w.verified_bytes(m.SOURCE/path,blobs[path]); assert blobs[path][1]==r[side+"_blob"] and m.sha(data)==r[side+"_sha256"]
        return data
    @functools.lru_cache(maxsize=8192)
    def snapshot(path,sha,mime,ahem):
        data=w.verified_bytes(m.SOURCE/path,blobs[path]);assert sha==m.sha(data)
        flags=("--certify-static","--standards-body-flow")+ (("--static-xhtml",) if mime=="application/xhtml+xml" else ("--recover-static-html",))
        return m.snapshot(exe,data,flags+(x.AHEM_FLAGS if ahem else extra))
    def run(r):
        return {**r,"preflight":{s:snapshot(r[s],r[s+"_sha256"],r[s+"_mime"],r[s+"_ahem"]) for s in ("test","reference")}}
    with ThreadPoolExecutor(a.jobs) as pool: results=list(pool.map(run, selected))
    admitted=[r for r in results if set(r["preflight"].values())=={"admitted"}]
    print(f"{len(selected)} selected; {len(admitted)} renderer admissions",flush=True)
    for r in results:r["disposition"]="native_refused"
    from tempfile import TemporaryDirectory
    @functools.lru_cache(maxsize=64)
    def raster(path,sha,mime,ahem):
        raw=w.verified_bytes(m.SOURCE/path,blobs[path]);assert sha==m.sha(raw)
        flags=("--certify-static","--standards-body-flow")+ (("--static-xhtml",) if mime=="application/xhtml+xml" else ("--recover-static-html",))
        with TemporaryDirectory(prefix="v56-css-render-") as temp:
            return w.zig_pixels(exe,m.RASTER,raw,Path(temp),"endpoint",native_args=flags+(x.AHEM_FLAGS if ahem else extra))
    def native(r):
        two=[raster(r[s],r[s+"_sha256"],r[s+"_mime"],r[s+"_ahem"]) for s in ("test","reference")]
        r["native"]={"status":"raster_refused","details":[z for z in two if isinstance(z,dict)]} if any(isinstance(z,dict) for z in two) else w.pair_status(*two,r["operator"])
    if a.batch:
        spec=importlib.util.spec_from_file_location("same_inkscape",Path(__file__).with_name("batch-raster.py"))
        batch=importlib.util.module_from_spec(spec);spec.loader.exec_module(batch)
        cache=a.output.parent
        def native_many(chunk):
            cases={};keys=[]
            for r in chunk:
                ids=[]
                for s in ("test","reference"):
                    path=r[s];flags=("--certify-static","--standards-body-flow")+(("--static-xhtml",) if r[s+"_mime"]=="application/xhtml+xml" else ("--recover-static-html",))
                    flags+=(x.AHEM_FLAGS if r[s+"_ahem"] else extra)
                    key=(path,flags,r[s+"_sha256"]);ids.append(key)
                    if key not in cases:
                        cases[key]=batch.capture_svg(w,exe,original(r,s),flags)
                keys.append(ids)
            images=batch.native_batch(w,m.RASTER,cache,cases.values()); lookup=dict(zip(cases,images,strict=True))
            for r,ids in zip(chunk,keys,strict=True):
                mapped=[lookup[key] for key in ids]
                r["native"]={"status":"raster_refused","details":[z for z in mapped if isinstance(z,dict)]} if any(isinstance(z,dict) for z in mapped) else w.pair_status(*mapped,r["operator"])
        with ThreadPoolExecutor(a.jobs) as pool:list(pool.map(native_many,[admitted[i:i+24] for i in range(0,len(admitted),24)]))
    else:
        with ThreadPoolExecutor(a.jobs) as pool:list(pool.map(native,admitted))
    print("Native rasters",Counter(r["native"]["status"] for r in admitted),flush=True)
    if admitted:replay_chromium(x,admitted,original)
    wins=[]
    for r in admitted:
        r["disposition"]="native_"+r["native"]["status"]+":chromium_"+r["chromium"]["status"]
        if r["native"]["status"]==r["chromium"]["status"]=="pass" and (not(r["test_ahem"] or r["reference_ahem"]) or r["chromium"]["font_requested"]):
            r["disposition"]="both_match_upstream_relationship";wins.append(r["url"])
    assert m.digest(exe)==native_sha and m.digest(m.CHROME)==m.helper.CHROME_SHA
    assert a.retain or not set(wins)&seen
    report.update(native_sha256=native_sha,chromium_sha256=m.helper.CHROME_SHA,results=results,dispositions=Counter(r["disposition"] for r in results),new_verified_ids=sorted(wins),lost_ids=sorted(retain-set(wins)),replayed_prior=bool(a.retain))
    if a.output.suffix==".gz":
        a.output.write_bytes(gzip.compress((json.dumps(report,sort_keys=True,separators=(",",":"))+"\n").encode(),mtime=0))
    else:w.write_json(a.output,report)
    print(report["dispositions"],flush=True)

def replay_chromium(x,admitted,original):
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    from threading import Thread
    from playwright.sync_api import sync_playwright,Error
    from tempfile import TemporaryDirectory
    from urllib.parse import quote
    m=x.m;w=x.wpt
    assets={r:((m.SOURCE/r[1:]).read_bytes(),v[2]) for r,v in x.AHEM_PINS.items()}
    pages={}
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_):pass
        def do_GET(self):
            entry=pages.get(self.path)
            if not entry:self.send_error(404);return
            raw,mime=entry
            self.send_response(200)
            for k,v in {"Content-Type":mime+("" if mime=="font/ttf" else "; charset=UTF-8"),"Content-Security-Policy":"default-src 'none'; style-src 'unsafe-inline' 'self'; font-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; sandbox allow-same-origin","X-Content-Type-Options":"nosniff","Cache-Control":"no-store","Content-Length":str(len(raw))}.items():self.send_header(k,v)
            self.end_headers(); self.wfile.write(raw)
    http=ThreadingHTTPServer(("127.0.0.1",0),Handler);thread=Thread(target=http.serve_forever,daemon=True);thread.start()
    origin=f"http://127.0.0.1:{http.server_port}"
    try:
        with sync_playwright() as pw,TemporaryDirectory(prefix="v56-css-chrome-") as t:
            chrome=pw.chromium.launch(executable_path=str(m.CHROME),headless=True,chromium_sandbox=True,args=["--disable-background-networking","--disable-sync","--no-first-run","--no-default-browser-check","--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
            for r in admitted:
                ctx=chrome.new_context(viewport={"width":w.WIDTH,"height":w.HEIGHT},device_scale_factor=1,java_script_enabled=False,service_workers="block")
                try:
                    captures=[];fetched=set()
                    for s in ("test","reference"):
                        route="/"+quote(r[s],safe="/");ahem=r[s+"_ahem"];mime=r[s+"_mime"]
                        pages.clear();pages[route]=(original(r,s),mime)
                        if ahem:pages.update(assets)
                        req=[];denied=[]
                        allow={origin+n for n in pages}
                        def route_request(z):
                            if z.request.method=="GET" and z.request.url in allow:req.append(z.request.url);z.continue_()
                            else:denied.append(z.request.url);z.abort()
                        ctx.route("**/*",route_request)
                        page=ctx.new_page();response=page.goto(origin+route,wait_until="load",timeout=8000)
                        if response is None or not response.ok or page.url!=origin+route or response.headers.get("content-type")!=mime+"; charset=UTF-8":raise ValueError("wrong_route_or_mime")
                        if page.locator("parsererror").count()!=0 or page.locator("html").count()!=1:raise ValueError("wrong_dom_or_xml_error")
                        pic=Path(t)/f"{s}.png";page.screenshot(path=pic,timeout=8000);page.close()
                        ctx.unroute("**/*",route_request)
                        if denied or req.count(origin+route)!=1 or (ahem and origin+x.AHEM_CSS not in req):raise ValueError("unexpected_routes")
                        fetched.update(req);captures.append(w.pixels(pic))
                    r["chromium"]={**w.pair_status(*captures,r["operator"]),"font_requested":origin+x.AHEM_TTF in fetched}
                except (Error,ValueError,OSError) as e:r["chromium"]={"status":"error","reason":str(e)[:200]}
                finally:ctx.close();pages.clear()
            chrome.close()
    finally:http.shutdown();http.server_close();thread.join()

if __name__=="__main__":main()
