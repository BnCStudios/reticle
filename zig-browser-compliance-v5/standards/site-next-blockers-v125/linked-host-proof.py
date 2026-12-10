"""Verify same local linked bytes and host programmatic scroll in both engines."""
from argparse import ArgumentParser
from contextlib import contextmanager
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import subprocess
import tempfile
from threading import Thread
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

PATH = "/probe/document.html"
SHEET = "/probe/exact.css"
HTML = b'<!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="./exact.css"></head><body><div id="above"></div><div id="sticky"></div><div id="below"></div><div id="footer"></div></body></html>'
CSS = b'body{margin:0;background:white}div{width:120px}#above{height:40px;background:blue}#sticky{position:sticky;top:0;height:12px;background:red}#below{height:26px;background:green}#footer{height:109px;background:yellow}'
OFFSET = (0, 23, 40, 55, 127, 0)

def sha(s):
    return sha256(s).hexdigest()

@contextmanager
def serving(html=HTML, css=CSS, refresh=False, redirect=False):
    requests = []
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_):
            pass
        def do_GET(self):
            requests.append(self.path)
            if self.path not in (PATH,SHEET):
                self.send_error(404)
                return
            doc = self.path == PATH
            payload = html if doc else css
            self.send_response(301 if doc and redirect else 200)
            self.send_header("Content-Type","text/html; charset=utf-8" if doc else "text/css; charset=utf-8")
            self.send_header("Content-Length",str(len(payload)))
            if doc and refresh:
                self.send_header("rEfReSh","0; url=/other")
            if doc and redirect:
                self.send_header("Location","/other")
            self.end_headers()
            self.wfile.write(payload)
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval":.02}, daemon=True)
        thread.start()
        try:
            yield server.server_port, requests
        finally:
            server.shutdown()
            thread.join()

def native(executable,port,offset,doc=PATH,sheet=SHEET):
    return subprocess.run([str(executable),"linked-scroll-fixture",str(port),doc,sheet,
                           "120","60",str(offset)],stdin=subprocess.DEVNULL,capture_output=True, timeout=15)

p = ArgumentParser()
p.add_argument("--chromium",type=Path,required=True)
p.add_argument("--zig",type=Path)
p.add_argument("--out",type=Path,required=True)
a=p.parse_args()
a.out.mkdir(exist_ok=True,parents=True)
chrome_sha = sha(a.chromium.read_bytes())
assert chrome_sha == "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
records = []
with sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
        args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    ctx = browser.new_context(viewport={"width":120,"height":60},device_scale_factor=1,
        offline=True,java_script_enabled=False,service_workers="block",color_scheme="light")
    base = "https://linked-scroll.test"
    served = []
    def route(r):
        assert r.request.method == "GET"
        asked = r.request.url
        assert asked in (base+PATH,base+SHEET), asked
        doc = asked==base+PATH
        r.fulfill(status=200,body=HTML if doc else CSS,
            content_type="text/html" if doc else "text/css",
            headers={"Content-Security-Policy":"default-src 'none'; style-src 'self'"})
        served.append(asked[len(base):])
    ctx.route("**/*",route)
    page=ctx.new_page()
    assert page.goto(base+PATH,wait_until="load").ok
    page.mouse.move(-16,-16)
    for index,y in enumerate(OFFSET):
        page.evaluate("y=>window.scrollTo({top:y,behavior:'instant'})",y)
        g=page.evaluate("""() => ({
            y:scrollY, h:document.scrollingElement.scrollHeight,
            sticky:document.querySelector('#sticky').getBoundingClientRect().top,
            below:document.querySelector('#below').getBoundingClientRect().top,
            hover:document.querySelectorAll(':hover').length, focus:document.activeElement.localName
        })""")
        assert g=={"y":y,"h":187,"sticky":max(40-y,0),"below":52-y,"hover":0,"focus":"body"},g
        ref=page.screenshot()
        with Image.open(BytesIO(ref)) as im:
            rgb=im.convert("RGB")
        row={"offset_y":y,"chromium_geometry":g,"chromium_rgb_sha256":sha(rgb.tobytes())}
        if a.zig:
            with serving() as (port, requests):
                res=native(a.zig.resolve(),port,y)
                assert requests==[PATH,SHEET],requests # two internal layouts, one stylesheet fetch
            assert res.returncode==0,res.stderr
            result=json.loads(res.stdout)
            assert result["state"]==dict(cause="host_instant_root_probe",offset_y=y,max_y=127,
                document_sha256=sha(HTML),stylesheet_sha256=sha(CSS)),result["state"]
            assert result["frame"]["actions"]==[]
            with tempfile.TemporaryDirectory() as tmp:
                svg=Path(tmp)/"frame.svg"
                svg.write_text(result["frame"]["svg"])
                png=Path(tmp)/"frame.png"
                subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page","--export-type=png",
                    "--export-width=120","--export-height=60",f"--export-filename={png}"],check=True,capture_output=True)
                with Image.open(png) as rendered:
                    got=rendered.convert("RGB")
                assert ImageChops.difference(rgb,got).getbbox() is None,(index,g)
            row["native_rgb_sha256"]=sha(got.tobytes())
        records.append(row)
    assert served==[PATH,SHEET]
    browser.close()

negatives=[]
if a.zig:
    for label, html, css, y, flags, path, sheet, expected_requests, diagnostic in (
        ("above-range",HTML,CSS,128,{},PATH,SHEET,[PATH,SHEET],"UnsupportedRootScrollOffset"),
        ("HTTP Refresh",HTML,CSS,1,{"refresh":True},PATH,SHEET,[PATH],"UnsupportedProgrammaticRootOrigin"),
        ("HTML refresh",HTML.replace(b"</head>",b'<meta HTTP-EQUIV="refresh" content="0;url=/other"></head>'),CSS,1,{},PATH,SHEET,[PATH],"UnsupportedProgrammaticRootOrigin"),
        ("authored autofocus",HTML.replace(b"<body>",b"<body><button autofocus></button>"),CSS,1,{},PATH,SHEET,[PATH],"UnsupportedProgrammaticRootOrigin"),
        ("actual fragment",HTML,CSS,1,{},PATH+"#sticky",SHEET,[],"InvalidDocumentPath"),
        ("different linked path",HTML,CSS,1,{},PATH,"/probe/different.css",[PATH],None),
        ("ambiguous dot slash",HTML.replace(b"./exact.css",b".//exact.css"),CSS,1,{},PATH,SHEET,[PATH],"InvalidStylesheetReference"),
        ("redirect",HTML,CSS,1,{"redirect":True},PATH,SHEET,[PATH],None),
        ("hover rules",HTML,CSS+b"#below:hover{background:red}",1,{},PATH,SHEET,[PATH,SHEET],None),
        ("hidden overflow",HTML,CSS+b"html{overflow:hidden}",1,{},PATH,SHEET,[PATH,SHEET],None),
        ("scroll snap",HTML,CSS+b"html{scroll-snap-type:y mandatory}",1,{},PATH,SHEET,[PATH,SHEET],None),
        ("inner scroll",HTML,CSS+b"#below{overflow:auto}",1,{},PATH,SHEET,[PATH,SHEET],None),
    ):
        with serving(html,css,**flags) as (port,requests):
            res=native(a.zig.resolve(),port,y,path,sheet)
            assert requests==expected_requests,(label,requests)
        assert res.returncode and not res.stdout,(label,res.stdout,res.stderr)
        if diagnostic:
            assert diagnostic.encode() in res.stderr,(label,res.stderr)
        negatives.append(dict(label=label,exit=res.returncode,stderr=res.stderr.decode().strip(),requests=requests))
report=dict(scope="authored immutable linked fixture; stateless host programmatic scroll; not wheel or Dashboard",
            native_verified=bool(a.zig),chromium_sha256=chrome_sha,html_sha256=sha(HTML),css_sha256=sha(CSS),
            frames=records,negative_controls=negatives)
if a.zig:
    report["native_sha256"]=sha(a.zig.read_bytes())
(a.out/"report.json").write_text(json.dumps(report,indent=2)+"\n")
