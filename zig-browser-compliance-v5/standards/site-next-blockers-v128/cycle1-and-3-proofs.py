"""Pinned dual-sheet order and real viewport-fixed overflow causal RGBs."""
import argparse
import hashlib
import json
import subprocess
import tempfile
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
from pathlib import Path
from threading import Thread
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

def sha(data):
    return hashlib.sha256(data).hexdigest()
DOC="/scroll/probe.html"
A="/scroll/first.css"
B="/scroll/second.css"
ORIGIN="https://linked-scroll-owners.test"
BASE_HTML=b'<!doctype html><head><link rel="stylesheet" href="./first.css"></head><body><div id="above"></div><div id="sticky"></div><div id="rest"></div><div id="fixed"></div><div id="tail"></div></body>'
A_CSS=b'body{margin:0;background:white}div{width:120px}#above{height:40px;background:blue}#sticky{position:sticky;top:0;height:12px;background:red}#rest{height:135px;background:green}'
B_CSS=b'#sticky{background:rgb(165, 42, 42)}#rest{height:136px}'
BOTH_HTML=BASE_HTML.replace(b"</head>",b'<link rel="stylesheet" href="/scroll/second.css"></head>')
SCOPES={
    "pair normal order": ({DOC:BOTH_HTML,A:A_CSS,B:B_CSS}, (A,B), 128, None),
    "pair reversed changes cascade": ({
        DOC:BOTH_HTML.replace(b'./first.css',b'.TEMP').replace(b'/scroll/second.css',b'./first.css').replace(b'.TEMP',b'/scroll/second.css'), A:A_CSS,B:B_CSS}, (B,A),127,None),
    "fixed visible at fractional max": ({DOC:BASE_HTML,A:A_CSS+b'#fixed{position:fixed;right:4px;bottom:3px;width:10px;height:8px;background:yellow}#tail{height:.5px}'},None,128,[106,49,10,8]),
    "fixed offscreen does not extend root": ({DOC:BASE_HTML,A:A_CSS+b'#fixed{position:fixed;left:15px;top:200px;width:10px;height:8px;background:yellow}'},None,127,[15,200,10,8]),
    "absolute contrast extends root": ({DOC:BASE_HTML,A:A_CSS+b'#fixed{position:absolute;left:15px;top:200px;width:10px;height:8px;background:yellow}'},None,148,None),
}

@contextmanager
def serve(assets):
    requested=[]
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_):
            pass
        def do_GET(self):
            requested.append(self.path)
            if self.path not in assets:
                self.send_error(404);return
            self.send_response(200)
            self.send_header("Content-Type","text/html; charset=utf-8" if self.path==DOC else "text/css; charset=utf-8")
            self.send_header("Content-Length",str(len(assets[self.path])))
            self.end_headers()
            self.wfile.write(assets[self.path])
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as s:
        job=Thread(target=s.serve_forever,kwargs={"poll_interval":.02},daemon=True)
        job.start()
        try:
            yield s.server_port,requested
        finally:
            s.shutdown()
            job.join()

def command(native,port,assets,order,y):
    if order:
        args=["linked-scroll-pair", str(port), DOC, sha(assets[DOC]),
            order[0],sha(assets[order[0]]),order[1],sha(assets[order[1]])]
    else:
        args=["linked-scroll-fixture", str(port), DOC,A]
    return [str(native.resolve()),*args,"120","60",str(y)]

def check_pixels(native,assets,order,y,max_y,expected):
    with serve(assets) as (port,requested):
        result=subprocess.run(command(native,port,assets,order,y),stdin=subprocess.DEVNULL,capture_output=True,timeout=15)
    assert requested==[DOC,*(order or (A,))],requested
    assert result.returncode==0,result.stderr
    data=json.loads(result.stdout)
    assert data["state"]["max_y"]==max_y and data["state"]["offset_y"]==y and data["frame"]["actions"]==[]
    assert data["state"]["document_sha256"]==sha(assets[DOC])
    if order:
        assert data["state"]["stylesheet_sha256"]==[sha(assets[k]) for k in order]
    with tempfile.TemporaryDirectory() as work:
        svg=Path(work)/"out.svg";png=Path(work)/"out.png"
        svg.write_text(data["frame"]["svg"])
        subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page","--export-type=png",
            "--export-width=120","--export-height=60",f"--export-filename={png}"],check=True,capture_output=True,timeout=15)
        with Image.open(png) as f:
            got=f.convert("RGB")
        assert ImageChops.difference(got,expected).getbbox() is None,(data["state"],requested)
        return sha(got.tobytes())

p=argparse.ArgumentParser()
p.add_argument("--chromium",type=Path,required=True)
p.add_argument("--out",type=Path,required=True)
p.add_argument("--zig",type=Path)
p.add_argument("--native-scope",choices=("pair","fixed","all"),default="all")
a=p.parse_args()
chromium_pin=sha(a.chromium.read_bytes())
assert chromium_pin=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
records={}
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
        args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    for name,(assets,order,max_y,fixed_rect) in SCOPES.items():
        ctx=browser.new_context(viewport={"width":120,"height":60},device_scale_factor=1,
            offline=True,java_script_enabled=False,service_workers="block")
        served=[]
        def route(r):
            assert r.request.method=="GET" and r.request.url.startswith(ORIGIN)
            key=r.request.url[len(ORIGIN):]
            assert key in assets,key
            served.append(key)
            r.fulfill(status=200,body=assets[key],content_type="text/html" if key==DOC else "text/css",
                headers={"Content-Security-Policy":"default-src 'none'; style-src 'self'"})
        ctx.route("**/*",route)
        page=ctx.new_page()
        assert page.goto(ORIGIN+DOC).ok
        page.mouse.move(-16,-16)
        rows=[]
        for y in (0,55,max_y):
            page.evaluate("y=>window.scrollTo({top:y,behavior:'instant'})",y)
            obs=page.evaluate("""() => {
              const box=s=>Array.from(Object.values(document.querySelector(s).getBoundingClientRect().toJSON()).slice(0,4));
              return {y:scrollY,h:document.scrollingElement.scrollHeight,sticky:box('#sticky'),
                  fixed:box('#fixed'),stickyColor:getComputedStyle(document.querySelector('#sticky')).backgroundColor,
                  hover:document.querySelectorAll(':hover').length};
            }""")
            assert obs["y"]==y and obs["h"]==max_y+60 and obs["sticky"][1]==max(40-y,0) and not obs["hover"],(name,obs)
            if fixed_rect:
                assert obs["fixed"]==fixed_rect,(name,y,obs)
            with Image.open(BytesIO(page.screenshot())) as f:
                wanted=f.convert("RGB")
            row=dict(offset_y=y,geometry=obs,chromium_rgb=sha(wanted.tobytes()))
            run_native=a.zig and (a.native_scope=="all" or (order and a.native_scope=="pair") or (not order and a.native_scope=="fixed"))
            if run_native and not name.startswith("absolute"):
                row["native_rgb"]=check_pixels(a.zig,assets,order,y,max_y,wanted)
            rows.append(row)
        assert served[0]==DOC and sorted(set(served))==sorted(assets)
        records[name]=rows
        ctx.close()
    browser.close()
pair=records["pair normal order"][1]
reverse=records["pair reversed changes cascade"][1]
assert pair["geometry"]["stickyColor"]=="rgb(165, 42, 42)" and reverse["geometry"]["stickyColor"]=="rgb(255, 0, 0)"
assert pair["chromium_rgb"]!=reverse["chromium_rgb"]
negatives=[]
if a.zig and a.native_scope in ("pair","all"):
    assets,order,_,_=SCOPES["pair normal order"]
    for label,mutation,argv_index,expected,reason in (
        ("document pin",{},4,[DOC],"FrozenDocumentIdentityMismatch"),
        ("first stylesheet pin",{},6,[DOC,A],"FrozenStylesheetIdentityMismatch"),
        ("second stylesheet pin",{},8,[DOC,A,B],"FrozenStylesheetIdentityMismatch"),
        ("second response changed",{B:B_CSS+b" "},None,[DOC,A,B],"FrozenStylesheetIdentityMismatch"),
    ):
        with serve({**assets,**mutation}) as (port,requested):
            argv=command(a.zig,port,assets,order,55)
            if argv_index:
                argv[argv_index]="0"*64
            result=subprocess.run(argv,capture_output=True,timeout=15)
        assert requested==expected and result.returncode and not result.stdout and reason.encode() in result.stderr,(label,result.stderr,requested)
        negatives.append(label)
a.out.write_text(json.dumps(dict(chromium_sha256=chromium_pin,scope="authored linked offline controls, not native Dashboard",
    cases=records,checked_native_negatives=negatives),indent=2)+"\n")
