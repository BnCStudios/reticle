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
chrome_sha=sha(a.chromium.read_bytes())
assert chrome_sha=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
html=HTML.replace(b"</body>",b'<div id="tail"></div></body>')
results=[]
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
        args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    for fraction in (31,32,50):
        css=CSS+f"#tail{{height:{fraction/64}px}}".encode()
        ctx=browser.new_context(viewport={"width":120,"height":60},device_scale_factor=1,
            offline=True,java_script_enabled=False,service_workers="block",color_scheme="light")
        original="https://fractional-linked.test"
        served=[]
        def route(r):
            assert r.request.method=="GET" and r.request.url in (original+PATH,original+SHEET)
            doc=r.request.url==original+PATH
            served.append(r.request.url[len(original):])
            r.fulfill(status=200,body=html if doc else css,
                content_type="text/html" if doc else "text/css",
                headers={"Content-Security-Policy":"default-src 'none'; style-src 'self'"})
        ctx.route("**/*",route)
        page=ctx.new_page()
        assert page.goto(original+PATH).ok
        page.mouse.move(-16,-16)
        max_y=127 if fraction<32 else 128
        for y in (0,55,max_y):
            page.evaluate("y=>window.scrollTo({top:y,behavior:'instant'})",y)
            geom=page.evaluate("""() => [scrollY,document.scrollingElement.scrollHeight,
                document.body.getBoundingClientRect().height,document.querySelector('#above').getBoundingClientRect().top,
                document.querySelector('#sticky').getBoundingClientRect().top,document.querySelector('#tail').getBoundingClientRect().height]""")
            expected=[y,max_y+60,187+fraction/64,-y,max(0,40-y),fraction/64]
            assert geom==expected,(geom,expected)
            with Image.open(BytesIO(page.screenshot())) as im:
                rgb=im.convert("RGB")
            row={"fraction_64":fraction,"offset":y,"max_y":max_y,
                 "chromium_geometry":geom,"chromium_rgb_sha256":sha(rgb.tobytes())}
            if a.zig:
                with serving(html,css) as (port, requests):
                    result=native(a.zig.resolve(),port,y)
                    assert requests==[PATH,SHEET],requests
                assert result.returncode==0,result.stderr
                snapshot=json.loads(result.stdout)
                assert snapshot["state"]==dict(cause="host_instant_root_probe",offset_y=y,max_y=max_y,
                    document_sha256=sha(html),stylesheet_sha256=sha(css)),snapshot["state"]
                assert snapshot["frame"]["actions"]==[]
                with tempfile.TemporaryDirectory() as tmp:
                    svg=Path(tmp)/"candidate.svg"
                    svg.write_text(snapshot["frame"]["svg"])
                    png=Path(tmp)/"candidate.png"
                    subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page","--export-type=png",
                        "--export-width=120","--export-height=60",f"--export-filename={png}"],check=True,capture_output=True)
                    with Image.open(png) as rendered:
                        got=rendered.convert("RGB")
                    assert ImageChops.difference(rgb,got).getbbox() is None,(fraction,y)
                row["native_rgb_sha256"]=sha(got.tobytes())
            results.append(row)
        assert served==[PATH,SHEET]
        ctx.close()
    browser.close()
negatives=[]
if a.zig:
    for name, source, css, y in (
        ("above rounded boundary",html,CSS+b"#tail{height:.5px}",129),
        ("fractional value outside exact px64 lane",html,CSS+b"#tail{height:.1px}",0),
        ("fractional paint deferred",html,CSS+b"#tail{height:.5px;background:blue}",0),
        ("nonterminal fractional layout deferred",html.replace(b"</body>",b'<div id="later"></div></body>'),
            CSS+b"#tail{height:.5px}#later{height:20px;background:blue}",0),
    ):
        with serving(source,css) as (port, requests):
            result=native(a.zig.resolve(),port,y)
        assert result.returncode and not result.stdout,(name,result.stdout,result.stderr)
        assert requests==[PATH,SHEET],(name,requests)
        negatives.append(dict(name=name,reason=result.stderr.decode().strip()))
report=dict(scope="authored bounded linked DPR1 normal flow; borrowed Chromium on identical input only",
    native_verified=bool(a.zig),chromium_sha256=chrome_sha,frames=results,negative_controls=negatives)
if a.zig:
    report["native_sha256"]=sha(a.zig.read_bytes())
(a.out/"report.json").write_text(json.dumps(report,indent=2)+"\n")
