"""Original pure specified-value WPT scripts, actual official Chromium harness, native typed replay."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from html.parser import HTMLParser
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
import json
from pathlib import Path
import re
import subprocess
import sys
from threading import Thread
from urllib.parse import quote

S=Path(__file__).resolve().parents[1]; ROOT=S.parents[1];sys.path.insert(0,str(S))
from wide_css import REVISION,git_blobs,verified_bytes,write_json
from wide_css_batch_v16 import seal
INV=ROOT/"wide-conformance-v16/css-inventory-v15.json"
TREE=ROOT/"chromium-reference-local/wpt-official-v7/source"
SOURCE=ROOT/"wpt-css-corpus-v12"/("wpt-"+REVISION)
CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
HELPERS={"/resources/testharness.js":"dd841a084662637b32b7f064b1816ab0b35f89d1","/resources/testharnessreport.js":"405a2d8b06f00fe8292e0e9d5b917e193cfd416c","/css/support/parsing-testcommon.js":"e2adffa46246f763f3fa369257a3d93a1af15aec"}
TAGS={"html","head","body","script","meta","link","title","div"}
META={"assert","assertion","description","timeout","author"}
CSP="default-src 'none'; script-src 'self' 'unsafe-inline'; style-src 'unsafe-inline'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
TOKEN=re.compile(r"""[ \r\n\t\u2028\u2029]+|//[^\r\n\u2028\u2029]*|/\*[\s\S]*?\*/|"(?:[^"\\\r\n\u2028\u2029]|\\[^\r\n\u2028\u2029])*"|'(?:[^'\\\r\n\u2028\u2029]|\\[^\r\n\u2028\u2029])*'|[A-Za-z_][A-Za-z_0-9]*|[(),;\[\]]""")
NAME=re.compile(r"[a-z][a-z-]{0,63}\Z")
URL=re.compile(r"(?:url\s*\(|@import|expression\s*\(|image-set\s*\()",re.I)
class Refusal(ValueError):pass
class Fixture(HTMLParser):
    def __init__(self,data):
        super().__init__(convert_charrefs=False)
        self.script=None;self.helpers=[];self.scripts=[];self.doctypes=0;self.started=False;self.target=False
        if len(data)>65536 or b"\0" in data:raise Refusal("document_bounds")
        self.feed(data.decode());self.close()
        if self.script is not None or self.doctypes!=1 or not self.scripts:raise Refusal("incomplete_script")
        if not {"/resources/testharness.js","/css/support/parsing-testcommon.js"}<=set(self.helpers) or len(self.helpers)!=len(set(self.helpers)):
            raise Refusal("helper_roster")
    def handle_starttag(self,tag,attrs):
        v=dict(attrs)
        if len(v)!=len(attrs) or tag not in TAGS or self.script is not None:raise Refusal("unproved_markup")
        if tag=="script":
            if set(v)-{"type","src"} or v.get("type","text/javascript")!="text/javascript" or ("src" in v and not v["src"]):
                raise Refusal("script_attributes")
            path=v.get("src");self.script=[path,""]
            if path is None:
                if "/css/support/parsing-testcommon.js" not in self.helpers:raise Refusal("helpers_after_fixture")
                self.started=True
            elif self.started or path not in HELPERS:raise Refusal("unverified_helper")
            else:self.helpers.append(path)
        elif tag=="meta":
            if v in ({"charset":"utf-8"},{"charset":"UTF-8"}):return
            if set(v)!={"name","content"} or (v["name"] not in META and not(v["name"]=="flags" and v["content"]=="invalid")):raise Refusal("unproved_meta")
        elif tag=="link":
            if set(v)-{"rel","href","title"} or v.get("rel") not in {"author","help","reviewer"} or not v.get("href"):raise Refusal("unproved_metadata_link")
        elif tag=="div":
            if v!={"id":"target"} or self.target:raise Refusal("unproved_target_element")
            self.target=True
        elif v and not(tag=="html" and set(v)=={"lang"}):raise Refusal("unproved_attributes")
    def handle_startendtag(self,tag,attrs):
        if tag not in {"meta","link"}:raise Refusal("self_closed_nonvoid")
        self.handle_starttag(tag,attrs)
    def handle_endtag(self,tag):
        if tag not in TAGS or (self.script is not None and tag!="script"):raise Refusal("unproved_end_tag")
        if tag=="script":
            if self.script is None:raise Refusal("script_closure")
            path,body=self.script;self.script=None
            if path is None:self.scripts.append(body)
            elif body.strip():raise Refusal("external_script_has_body")
    def handle_decl(self,data):
        if data.lower().strip()!="doctype html" or self.started:raise Refusal("nonstandard_doctype")
        self.doctypes+=1
    def unknown_decl(self,data):raise Refusal("unproved_declaration")
    def handle_pi(self,data):raise Refusal("processing_instruction")
    def handle_data(self,data):
        if self.script is not None:self.script[1]+=data

def str_lit(raw):
    if not raw or raw[0] not in "'\"":raise Refusal("nonliteral_argument")
    value=[];i=1
    while i<len(raw)-1:
        c=raw[i];i+=1
        if c!="\\":value.append(c);continue
        c=raw[i];i+=1
        if c in "'\"\\/":value.append(c)
        elif c in "nrtbfv":value.append(dict(zip("nrtbfv","\n\r\t\b\f\v"))[c])
        elif c in "xu":
            n=2 if c=="x" else 4;h=raw[i:i+n]
            if len(h)!=n or not re.fullmatch("[a-fA-F0-9]+",h):raise Refusal("unproved_escape")
            value.append(chr(int(h,16)));i+=n
        else:raise Refusal("unproved_escape")
    try:text="".join(value).encode("utf-16-le","surrogatepass").decode("utf-16-le")
    except UnicodeError:raise Refusal("native_transport_lone_surrogate")
    if "\0" in text or len(text.encode())>8192:raise Refusal("value_transport_bound")
    return text

def parse_calls(body):
    tokens=[];i=0
    while i<len(body):
        t=TOKEN.match(body,i)
        if not t:raise Refusal("unproved_javascript_token")
        v=t[0];i=t.end()
        if not(v.isspace() or v.startswith(("//","/*"))):tokens.append(v)
    i=0
    def peek():return tokens[i] if i<len(tokens) else ""
    def take(want=None):
        nonlocal i
        v=peek()
        if not v or want is not None and want!=v:raise Refusal("unproved_call_shape")
        i+=1;return v
    rows=[]
    while peek():
        kind=take()
        if kind not in {"test_valid_value","test_invalid_value"}:raise Refusal("unsupported_or_partial_helper")
        take("(");prop=str_lit(take());take(",");value=str_lit(take());expect=[]
        if not NAME.fullmatch(prop) or URL.search(value):raise Refusal("unproved_property_or_resource_value")
        valid=kind=="test_valid_value"
        if valid:
            if peek()!=",":expect=[value]
            else:
                take(",")
                if peek()=="[":
                    take("[");expect=[str_lit(take())]
                    while peek()==",":
                        take(",")
                        if peek()=="]":break
                        expect.append(str_lit(take()))
                    take("]")
                else:expect=[str_lit(take())]
        take(")");take(";")
        if any(URL.search(v) for v in expect) or len(expect)>8:raise Refusal("unproved_expected_serialization")
        rows.append({"property":prop,"value":value,"accepted":valid,"expected":expect})
    return rows

def expected_name(x):
    value=json.dumps(x["value"],ensure_ascii=False,separators=(",",":"))
    return "e.style['"+x["property"]+"'] = "+value+(" should set" if x["accepted"] else " should not set")+" the property value"

def enrollment():
    blobs=git_blobs(TREE);seal(INV,blobs); d=json.loads(INV.read_bytes()); fixtures=[];stats=Counter();refused=Counter()
    sys.path.insert(0,str(SOURCE/"tools"))
    import localpaths
    from manifest.sourcefile import SourceFile
    for r in d["files"]:
        if r["type"]!="testharness":continue
        p=r["path"];stats["testharness_files"]+=1
        if not p.endswith((".html",".htm")):refused["non_classic_html"]+=1;continue
        raw=verified_bytes(SOURCE/p,blobs[p])
        if b"test_valid_value" not in raw and b"test_invalid_value" not in raw:refused["no_witness"]+=1;continue
        stats["witness_files"]+=1
        try:
            f=Fixture(raw);calls=[c for script in f.scripts for c in parse_calls(script)]
            case_kind,variants=SourceFile(str(SOURCE),p,"/",hash=blobs[p][1],contents=raw).manifest_items()
            if case_kind!="testharness" or [v.url for v in variants]!=["/"+p]:
                raise Refusal("noncanonical_or_multiple_official_variants")
            if not 1<=len(calls)<=512 or len({expected_name(c) for c in calls})!=len(calls):
                raise Refusal("zero_duplicate_or_excess_calls")
        except (Refusal,UnicodeError) as e:refused[str(e)]+=1;continue
        fixtures.append({"path":p,"id":"/"+p,"blob":blobs[p][1],"sha256":sha256(raw).hexdigest(),"helpers":f.helpers,"calls":calls})
    return fixtures,stats,refused

def helpers():
    result={}
    for path,oid in HELPERS.items():
        meta=subprocess.check_output(["git","-C",str(TREE),"ls-tree",REVISION,path[1:]],text=True).split("\t",1)[0].split()
        if meta[1:]!=["blob",oid]:raise ValueError("Pinned helper changed")
        result[path]=verified_bytes(SOURCE/path[1:],(meta[0],oid))
    return result

def native_query(exe,key):
    prop,value=key
    payload=(prop+"\0"+value).encode()
    if len(payload)>2048:return {"status":"unsupported_transport"}
    try:
        cp=subprocess.run([str(exe)],input=payload,capture_output=True,timeout=5)
        if cp.returncode or cp.stderr:return {"status":"native_error","exit":cp.returncode}
        got=json.loads(cp.stdout)
        if set(got)!={"status","serialized"} or got["status"] not in {"valid","invalid","unsupported"} or not isinstance(got["serialized"],str):
            raise ValueError("Wrong CLI schema")
        if bool(got["serialized"]) != (got["status"]=="valid"):
            raise ValueError("Invalid CSSOM result shape")
        return got
    except (OSError,ValueError,subprocess.SubprocessError) as e:
        return {"status":"native_error","error":type(e).__name__}


def assess(case,observed):
    status=observed["status"]
    if status not in {"valid","invalid"}:return status
    if case["accepted"]:
        return "pass" if status=="valid" and observed["serialized"] in case["expected"] else "mismatch"
    return "pass" if status=="invalid" else "mismatch"


INIT="""(() => {
  document.addEventListener("DOMContentLoaded", () => {
    if(typeof add_completion_callback!=="function") {window.__dotCSSOM={error:"missing_harness"};return;}
    add_completion_callback((tests,status)=>{
      window.__dotCSSOM={status:status.status,tests:tests.map(t=>({name:t.name,status:t.status}))};
    });
  }, {once:true});
})();"""


def serve(pages):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*args):pass
        def do_GET(self):
            payload=pages.get(self.path)
            if payload is None:self.send_error(404);return
            self.send_response(200);self.send_header("Content-Length",str(len(payload)))
            self.send_header("Content-Type","application/javascript; charset=utf-8" if self.path.endswith(".js") else "text/html; charset=utf-8")
            self.send_header("Content-Security-Policy",CSP)
            self.send_header("X-Content-Type-Options","nosniff")
            self.send_header("Cache-Control","no-store")
            self.end_headers(); self.wfile.write(payload)
    server=ThreadingHTTPServer(("127.0.0.1",0),Handler)
    thread=Thread(target=server.serve_forever,daemon=True);thread.start()
    return server,thread


def chromium_run(exe,fixtures,authored):
    from playwright.sync_api import sync_playwright,Error
    pool=helpers()
    for row in fixtures:
        path=quote(row["id"],safe="/")
        data=verified_bytes(SOURCE/row["path"],("100644",row["blob"]))
        if sha256(data).hexdigest()!=row["sha256"]:raise ValueError("Exact fixture changed before Chrome")
        pool[path]=data
    for row in authored:pool[row["id"]]=row["source"]
    server,thread=serve(pool);origin=f"http://127.0.0.1:{server.server_port}"
    answers={}
    try:
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=str(exe),headless=True,chromium_sandbox=True,args=[
                "--disable-background-networking","--disable-sync","--no-first-run","--no-default-browser-check",
                "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
            try:
                for row in [*authored,*fixtures]:
                    path=quote(row["id"],safe="/")
                    permitted={origin+path,*(origin+name for name in row["helpers"])}
                    seen=[];denied=[]
                    with browser.new_context(service_workers="block") as ctx:
                        ctx.add_init_script(INIT)
                        def route(r):
                            if r.request.url in permitted and r.request.method=="GET":
                                seen.append(r.request.url);r.continue_()
                            else:denied.append(r.request.url);r.abort()
                        ctx.route("**/*",route)
                        page=ctx.new_page()
                        try:
                            response=page.goto(origin+path,wait_until="load",timeout=20000)
                            if not response or not response.ok or response.headers.get("content-security-policy")!=CSP:
                                answers[row["id"]]={"status":"reference_error","reason":"fixture_response"};continue
                            data=page.wait_for_function("window.__dotCSSOM !== undefined",timeout=20000)
                            report=page.evaluate("window.__dotCSSOM")
                        except (Error,OSError) as e:
                            answers[row["id"]]={"status":"reference_error","reason":type(e).__name__};continue
                    wanted=[expected_name(c) for c in row["calls"]]
                    actual=report.get("tests") or []
                    good_context=len(seen)==len(permitted) and set(seen)==permitted and not denied
                    coverage=[x["name"] for x in actual]==wanted
                    match=report.get("status")==0 and good_context and coverage and all(x["status"]==0 for x in actual)
                    answers[row["id"]]={"status":"match" if match else "reference_gap","harness_status":report.get("status"),
                       "expected_case_count":len(wanted),"actual_case_count":len(actual),"complete_names":coverage,
                       "all_requests_expected":good_context,"tests":actual}
            finally:browser.close()
    finally:server.shutdown();server.server_close();thread.join()
    return answers


def authored():
    samples={
        "valid_roundtrip":('test_valid_value("flex-direction","ROW","row");',True),
        "genuine_invalid":('test_invalid_value("flex-direction","nonexistent");',True),
        "false_claim_wrong_serialization":('test_valid_value("flex-direction","row","column");',False),
        "false_claim_valid_as_invalid":('test_invalid_value("flex-direction","row");',False),
    }
    header="<!doctype html>"+''.join('<script src="'+name+'"></script>' for name in HELPERS)
    return [{"id":"/authored/"+key+".html","source":(header+"<script>"+body+"</script>").encode(),
             "helpers":list(HELPERS),"calls":parse_calls(body),"pass_expected":wanted}
                for key,(body,wanted) in samples.items()]


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native",type=Path);p.add_argument("--chromium",type=Path)
    p.add_argument("--output",type=Path);p.add_argument("--jobs",type=int,choices=range(1,7),default=4)
    a=p.parse_args()
    fixtures,stats,refused=enrollment()
    report={"revision":REVISION,"inventory_sha256":sha256(INV.read_bytes()).hexdigest(),"population":40514,
            "statistics":stats,"testharness_variants":8412,"excluded_testharness_variants":8412-len(fixtures),
            "admitted":len(fixtures),"assertions":sum(len(x["calls"]) for x in fixtures),
            "refused":refused,"helpers":{path:{"blob":HELPERS[path],"sha256":sha256(data).hexdigest()} for path,data in helpers().items()}}
    print(json.dumps({k:v for k,v in report.items() if k!="helpers"}),flush=True)
    if a.native:
        exe=a.native.resolve(strict=True);hash_native=sha256(exe.read_bytes()).hexdigest()
        controls=authored(); keys=sorted({(c["property"],c["value"]) for r in [*controls,*fixtures] for c in r["calls"]})
        with ThreadPoolExecutor(max_workers=a.jobs) as pool:
            actual=dict(zip(keys,pool.map(lambda k:native_query(exe,k),keys),strict=True))
        tally=Counter()
        for r in [*controls,*fixtures]:
            observations=[actual[c["property"],c["value"]] for c in r["calls"]]
            results=[assess(c,o) for c,o in zip(r["calls"],observations,strict=True)]
            r.update(native_observations=observations,native_case_status=results,native_complete=all(v=="pass" for v in results))
            tally.update(results)
        candidates=[r for r in fixtures if r["native_complete"]]
        report.update(native_sha256=hash_native,native_case_outcomes=tally,native_complete=len(candidates),unique_native_queries=len(keys))
        print(json.dumps({"native_complete":len(candidates),"native_case_outcomes":tally}),flush=True)
        if a.chromium:
            browser=a.chromium.resolve(strict=True)
            if sha256(browser.read_bytes()).hexdigest()!=CHROME:raise ValueError("Wrong Chromium pin")
            reference=chromium_run(browser,candidates,controls)
            for r in controls:
                r["chromium"]=reference[r["id"]]
                if not r["chromium"]["complete_names"] or not r["chromium"]["all_requests_expected"] or r["chromium"]["harness_status"]!=0:
                    raise ValueError("Failed exact Chromium control setup")
                if r["native_complete"]!=r["pass_expected"] or (r["chromium"]["status"]=="match")!=r["pass_expected"]:
                    raise ValueError("Native/reference controls do not discriminate")
            for r in fixtures:
                r["chromium"]=reference.get(r["id"],{"status":"not_attempted_native_incomplete"})
            verified=sorted(r["id"] for r in candidates if r["chromium"]["status"]=="match")
            report.update(chromium_sha256=CHROME,verified_ids=verified,verified_complete_fixtures=len(verified),
                          authored_controls=[{k:v for k,v in r.items() if k!="source"} for r in controls],
                          reference_outcomes=dict(Counter(r["chromium"]["status"] for r in fixtures)))
            print(json.dumps({"verified_complete_fixtures":len(verified),"reference_outcomes":report["reference_outcomes"]}),flush=True)
        if sha256(exe.read_bytes()).hexdigest()!=hash_native:raise ValueError("Native binary changed during replay")
    report["results"]=fixtures
    if a.output:write_json(a.output,report)


if __name__=="__main__":main()
