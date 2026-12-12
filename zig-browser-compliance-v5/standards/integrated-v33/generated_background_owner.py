"""Offline native generated-background census gate; unserved is never 404."""
from argparse import ArgumentParser
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import hashlib
import json
from pathlib import Path
import subprocess
from threading import Thread
from urllib.parse import urlsplit

from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

ORIGIN = "https://image-census.invalid"
DOC, CSS, ICON = "/index.html", "/styles.css", "/art/guard.svg"
ANCHOR = "/art/positive.svg"
CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
REVISION = "@03768130ff041b65ae5b9ec12e4f1902756ffb44"
FONTPATH = "/media/protocol/fonts/mozilla-text/MozillaText-Regular.71c103450d6d.woff2"
WOFF = "1153e6a3191bb14dd40cf167d93ab5da23799309cb096c705f3fe6e06fb8d2af"
SFNT = "79b804f3c77385c19e293890a58edb5f5f67d21bf1d470f942ce488d2f806e0f"
ART = b'<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><path fill="#cc1753" d="M0 0h32v32H0z"/></svg>'
ANCHOR_ART = ART.replace(b"#cc1753", b"#14798a")
HEAD = b'<!doctype html><html><head><link rel="stylesheet" href="/styles.css"></head><body>'
BLOCKS = {
    "label": b'<div id="label"></div>',
    "spacer": b'<div id="spacer"></div>',
    "host": b'<div id="host"></div>',
    "ordinary": b'<div id="ordinary"></div>',
}
ORDER = {
    "both-off": ("label","spacer","host","ordinary"),
    "principal-visible": ("label","ordinary","spacer","host"),
    "generated-visible": ("label","host","spacer","ordinary"),
}
FORMAT = ('@font-face{font-display:swap;font-family:Mozilla Text;font-style:normal;font-weight:400;src:url("' + FONTPATH
    + '") format("woff2")}'
      'html,body{margin:0}'
      '#label{background:#dddddd;width:160px;height:32px;display:block}'
      '#spacer{display:block;height:840px}'
      '#host{display:block;position:relative;width:220px;height:72px}'
      '#ordinary{display:block;width:180px;height:34px}'
)
RESOURCE = 'background-image:url(' + ICON + ');background-size:32px 32px;background-repeat:no-repeat'
PSEUDO = ('#host::before,#host::after{content:"";display:block;position:absolute;top:0;bottom:0;width:32px;'
          + RESOURCE + '}#host::before{left:20px}#host::after{right:20px}')
ORDINARY = '#ordinary{' + RESOURCE + '}'


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def fixture(case, image=True):
    source = HEAD + b''.join(BLOCKS[x] for x in ORDER[case]) + b'</body></html>'
    style = (FORMAT + (PSEUDO + ORDINARY if image else '')).encode()
    return {DOC:("text/html; charset=utf-8",source),CSS:("text/css",style)}


@contextmanager
def loopback(resources):
    wire = []
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            hit = resources.get(self.path)
            wire.append([self.path,200 if hit is not None else 421])
            if hit is None:
                self.send_response(421)
                self.send_header("Content-Length","0")
                self.end_headers()
                return
            mime,data=hit
            self.send_response(200)
            self.send_header("Content-Length",str(len(data)))
            self.send_header("Content-Type",mime)
            self.end_headers()
            self.wfile.write(data)
        def log_message(self,*_):
            pass
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        t=Thread(target=server.serve_forever,kwargs={"poll_interval":0.04},daemon=True)
        t.start()
        try:
            yield server.server_port,wire
        finally:
            server.shutdown()
            t.join()


def chrome_view(browser, woff, resources, height, present):
    allowed=resources | {FONTPATH:("font/woff2",woff)}
    if present:
        allowed[ICON]=("image/svg+xml",ART)
    observed={}
    with browser.new_context(service_workers="block",offline=True,java_script_enabled=False,device_scale_factor=1,
                             viewport={"width":1280,"height":height}) as ctx:
        def serve(r):
            u=urlsplit(r.request.url)
            assert r.request.method=="GET" and u.netloc=="image-census.invalid" and u.scheme=="https" and not u.query
            if u.path not in allowed:
                observed[u.path]="unserved"
                r.abort()
                return
            kind, body=allowed[u.path]
            observed[u.path]="available"
            r.fulfill(status=200,body=body,content_type=kind)
        ctx.route("**/*",serve)
        page=ctx.new_page()
        assert page.goto(ORIGIN+DOC,wait_until="load").ok
        page.evaluate("() => document.fonts.ready.then(() => true)")
        geometry=page.evaluate('''() => Object.fromEntries([...document.querySelectorAll("div")].map(e=>{
             const r=e.getBoundingClientRect(); return [e.id,[r.x,r.y,r.width,r.height]];
        }))''')
        png=page.screenshot()
    return {"requests":observed,"boxes":geometry},png


def pixels(a,b):
    with Image.open(BytesIO(a)) as x, Image.open(BytesIO(b)) as y:
        out=ImageChops.difference(x.convert("RGB"),y.convert("RGB"))
        return out.getbbox(),sum(bool(any(pixel)) for pixel in out.get_flattened_data())


def run_native(args, resources, height, enrolled=None, *, path=ICON, body=ART):
    wire_resources=resources | ({path:("image/svg+xml",body)} if enrolled is True else {})
    with loopback(wire_resources) as (port,wire):
        cmd=[args.native,str(port),"--capture-origin",ORIGIN,"--document-path",DOC,"--capture-sheet",CSS,
             "--certify-static","--fixed-first-frame","--standards-body-flow","--viewport","1280",str(height),
             "--capture-font-face","Mozilla Text","400",FONTPATH,WOFF,SFNT,args.woff,args.sfnt]
        if enrolled is not None:
            values=[ORIGIN.encode(),DOC.encode(),resources[DOC][1],resources[CSS][1]]
            seal=sha(b"offline-css-image-capture/v1\0"+b"".join(len(v).to_bytes(8,"little")+v for v in values))
            cmd+=["--capture-image-input",seal,"--expect-image-svg",path,sha(body),str(len(body))]
        r=subprocess.run(cmd,input=b"",capture_output=True,timeout=20)
    expected=[[name,200] for name in resources]
    if enrolled is not None:
        expected.append([path,200 if enrolled else 421])
    assert wire==expected,(wire,r.stderr)
    assert bool(r.stdout)==(r.returncode==0),r.stderr
    out=json.loads(r.stdout) if r.stdout else None
    return {"exit":r.returncode,"stderr":r.stderr.decode(),"requests":wire,
            "svg_sha256":sha(out["svg"].encode()) if out else None,"actions":out["actions"] if out else None}


if __name__=="__main__":
    p=ArgumentParser(description=__doc__)
    for n in ("native","chromium","woff","sfnt"):
        p.add_argument("--"+n,required=True,type=Path)
    p.add_argument("--candidate",action="store_true")
    args=p.parse_args()
    font=args.woff.read_bytes()
    assert sha(font)==WOFF and sha(args.sfnt.read_bytes())==SFNT and sha(args.chromium.read_bytes())==CHROME
    runs={}
    with sync_playwright() as pw:
        b=pw.chromium.launch(executable_path=args.chromium,chromium_sandbox=True,
                             args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        assert b.new_browser_cdp_session().send("Browser.getVersion")["revision"]==REVISION
        for case,height in (("both-off",800),("both-off",1000),("principal-visible",800),("generated-visible",800)):
            resources=fixture(case)
            available,ap=chrome_view(b,font,resources,height,True)
            unserved,up=chrome_view(b,font,resources,height,False)
            assert available["boxes"]==unserved["boxes"]
            assert available["requests"].get(ICON)=="available" and unserved["requests"].get(ICON)=="unserved"
            bbox,pixel_count=pixels(ap,up)
            expect=(case,height)==("both-off",800)
            assert bool(pixel_count)==(not expect),(case,height,pixel_count)
            reference={"available":available,"unserved":unserved,"pixel_count":pixel_count,"bbox":bbox}
            control=run_native(args,fixture(case,False),height)
            assert control["exit"]==0,control
            old_or_candidate=run_native(args,resources,height)
            # Linked font authorization alone does not prove the image input;
            # no broker/image transcript must remain a true refusal.
            assert old_or_candidate["exit"] and "UnprovedBackgroundImageRoute" in old_or_candidate["stderr"],old_or_candidate
            def with_anchor(src):
                extra = ("#label{background-image:url("+ANCHOR+");background-size:32px 32px;background-repeat:no-repeat}").encode()
                return src | {CSS:(src[CSS][0],src[CSS][1]+extra)}
            anchored = with_anchor(resources)
            control_with_ink = run_native(args,with_anchor(fixture(case,False)),height,True,path=ANCHOR,body=ANCHOR_ART)
            assert control_with_ink["exit"]==0 and control_with_ink["svg_sha256"]!=control["svg_sha256"],control_with_ink
            candidate = run_native(args,anchored,height,True,path=ANCHOR,body=ANCHOR_ART)
            if args.candidate and expect:
                assert candidate["exit"]==0,candidate
                assert candidate["svg_sha256"]==control_with_ink["svg_sha256"] and candidate["actions"]==control_with_ink["actions"]
            else:
                assert candidate["exit"] and "UnprovedBackgroundImageRoute" in candidate["stderr"],candidate
            runs[f"{case}/{height}"]={"uncertified_native":old_or_candidate,"native":candidate,
                "native_painted_control":control_with_ink,"native_geometry_control":control,"chromium":reference,
                "source_sha256":{k:sha(v[1]) for k,v in anchored.items()}}
        b.close()
    # Same resource broker, still explicitly authorized by full digest.
    # An unserved expected positive body is never converted to missing ink.
    passive=fixture("both-off",False)
    supplied=run_native(args,passive,800,True)
    unserved=run_native(args,passive,800,False)
    assert supplied["exit"]==0 and unserved["exit"]!=0 and unserved["svg_sha256"] is None,(supplied,unserved)
    print(json.dumps({"candidate_enabled":args.candidate,"native_sha256":sha(args.native.read_bytes()),"runs":runs,
                      "existing_broker": {"explicit_full_body":supplied,"registered_but_unserved":unserved}},indent=2,sort_keys=True))
