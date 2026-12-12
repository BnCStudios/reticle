"""Installed synthetic input with ordinary list/Grid/card owners, no external I/O."""
from argparse import ArgumentParser
from pathlib import Path
from io import BytesIO
import resource,json
from PIL import Image
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
from urllib.parse import urlsplit
import subprocess
from playwright.sync_api import sync_playwright

from generated_background_owner import DOC, CSS, ORIGIN, ART, FORMAT, HEAD, FONTPATH, WOFF, SFNT, CHROME, REVISION, sha

ALT = "/art/other.svg"
ALT_ART = ART.replace(b"#cc1753", b"#14798a")
MIME = "image/svg+xml"
SVG = "/frame.svg"
LIM = 8 * 1024 * 1024

def transcript(resources):
    values = [ORIGIN.encode(), DOC.encode(), resources[DOC][1], resources[CSS][1]]
    return sha(b"offline-css-image-capture/v1\0"+b"".join(len(v).to_bytes(8, "little")+v for v in values))


@contextmanager
def loopback(resources, doc_headers):
    wire = []
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            value = resources.get(self.path)
            status = 200 if value is not None else 421
            wire.append([self.path, status])
            self.send_response(status)
            if self.path == DOC:
                for key, val in doc_headers:
                    self.send_header(key, val)
            if value is None:
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            mime, data = value
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Content-Type", mime)
            self.end_headers()
            self.wfile.write(data)
        def log_message(self, *_):
            pass
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval": .04}, daemon=True)
        thread.start()
        try:
            yield server.server_port, wire
        finally:
            server.shutdown()
            thread.join()


def chrome(browser, font, html_css, height, resources, *, native_svg=None):
    allow = html_css | {FONTPATH:("font/woff2", font)} | dict(resources)
    if native_svg is not None:
        allow = {SVG:(MIME,native_svg.encode())}
    wire = {}
    with browser.new_context(offline=True, service_workers="block", device_scale_factor=1,
                             java_script_enabled=False, viewport={"width":1280,"height":height}) as ctx:
        def route(r):
            u = urlsplit(r.request.url)
            if (u.scheme,u.netloc,u.query,r.request.method) != ("https","image-census.invalid","","GET"):
                r.abort()
                raise AssertionError("out-of-fixture request")
            if u.path in allow:
                kind, data = allow[u.path]
                wire[u.path] = "available"
                r.fulfill(status=200, body=data, content_type=kind)
            else:
                wire[u.path] = "unserved"
                r.abort()
        ctx.route("**/*", route)
        page = ctx.new_page()
        assert page.goto(ORIGIN+(DOC if native_svg is None else SVG), wait_until="load").ok
        boxes = page.evaluate("""() => {
           function rect(r){return [r.x,r.y,r.width,r.height]}
           return Object.fromEntries([...document.querySelectorAll("div")].map(e=>
              [e.id,{box:rect(e.getBoundingClientRect()),fragments:[...e.getClientRects()].map(rect),
                before:getComputedStyle(e,"::before").position, after:getComputedStyle(e,"::after").position}]))
        }""") if native_svg is None else None
        image=page.screenshot()
    return {"requests":wire,"boxes":boxes},image


def rgba(image,xy):
    from io import BytesIO
    from PIL import Image
    with Image.open(BytesIO(image)) as decoded:
        return decoded.convert("RGB").getpixel(xy)




K='/art/card-mark.svg'
N='/art/card-mark-indexed.png'
MIME_PNG='image/png'
FONT=FORMAT[:FORMAT.index('html,body')]
CARD_HTML=(HEAD+b'<div id="anchor"></div><div id="space"></div><main><ul><li>'
             b'<a href="/details" class="card"></a>'
             b'</li></ul></main></body></html>')
CARD_STYLE=(FONT+'html,body{margin:0}body{font-size:16px}'
 'main{padding:1px 24px 0}ul,li{display:block;list-style:none;margin:0;padding:0}#anchor{display:block;width:40px;height:32px;'
 'background-image:url('+ALT+');background-repeat:no-repeat;background-size:32px 32px}'
 '.card{display:grid;grid-template-columns:repeat(2,1fr);grid-template-rows:32px;position:relative;text-decoration:none;color:#232323;'
 'margin-left:-24px;margin-right:-24px;padding:20px 48px;border-bottom:2px solid black;border-top:2px solid black}'
 '.card span{display:block;padding:16px 0}')
SHAPE='.card::before,.card::after{content:"";position:absolute;display:block;top:0;bottom:0;width:32px;background-size:32px 32px;background-repeat:no-repeat}'
def golden_png():
    im=Image.new('P',(32,32),1)
    im.putpalette([0,0,0,206,23,163]+[0]*762)
    b=BytesIO(); im.save(b,format='PNG')
    return b.getvalue()
PNG_DATA=golden_png()
def case(*, spacer=860, pose="", image=True, reverse=False, absent=False):
    def side(a,b):
        return {".card::before":a if not reverse else b,".card::after":b if not reverse else a}
    suffix=''
    if image:
        suffix=SHAPE+''.join(s+'{'+k+':20px}' for s,k in side('left','right').items())
        suffix+='.card::before{background-image:url('+N+')}.card::after{background-image:url('+K+')}'
    if absent:suffix+='.card::after{content:none}'
    return {DOC:('text/html; charset=utf-8',CARD_HTML),CSS:('text/css',(CARD_STYLE+'#space{height:'+str(spacer)+'px}'+suffix+pose).encode())}
def execute(args,data,height,route=None, *, with_svg=False, scroll=0):
    assets={ALT:(MIME,ALT_ART)}
    if route in (K,"both"):assets[K]=(MIME,ART)
    if route in (N,"both"):assets[N]=(MIME_PNG,PNG_DATA)
    with loopback(data|assets,()) as (port,wire):
        command=[str(args.native),str(port),"--document-path",DOC,"--certify-static","--fixed-first-frame",
            "--standards-body-flow","--viewport","1280",str(height),"--capture-origin",ORIGIN,"--capture-sheet",CSS,
            "--capture-font-face","Mozilla Text","400",FONTPATH,WOFF,SFNT,str(args.woff),str(args.sfnt),
            "--capture-image-input",transcript(data),"--expect-image-svg",ALT,sha(ALT_ART),str(len(ALT_ART))]
        if route in (K,"both"):command+=["--expect-image-svg",K,sha(ART),str(len(ART))]
        if route in (N,"both"):command+=["--expect-image-png",N,sha(PNG_DATA),str(len(PNG_DATA))]
        if scroll:command+=["--scroll",str(scroll)]
        p=subprocess.run(command,input=b"",capture_output=True,timeout=28)
    assert wire==([] if scroll else [[path,200] for path in (data|assets)]),(wire,p.stderr)
    assert bool(p.stdout)==(p.returncode==0),(p.returncode,p.stderr)
    parsed=json.loads(p.stdout) if p.stdout else None
    output=parsed["svg"].lower() if parsed else ""
    return {"exit":p.returncode,"wire":wire,"stdout_bytes":len(p.stdout),
            **({"native_svg":parsed["svg"]} if parsed and with_svg else {}),
            "svg_sha256":sha(parsed["svg"].encode()) if parsed else None,
            "actions":parsed["actions"] if parsed else None,"stderr":p.stderr.decode()}
def main():
    p=ArgumentParser(description=__doc__)
    for n in ("native","woff","sfnt"):
        p.add_argument("--"+n, type=Path,required=True)
    p.add_argument("--mode",choices=("observe","verify"),required=True)
    p.add_argument("--chromium",type=Path)
    a=p.parse_args()
    assert resource.getrlimit(resource.RLIMIT_STACK)==(LIM,LIM)
    assert sha(a.woff.read_bytes())==WOFF and sha(a.sfnt.read_bytes())==SFNT
    seen={}
    controls={}
    for name,opts,height,route,can_frame in (
        ('before-indexed-retained',{},800,N,True),
        ('after-svg-retained',{},800,K,True),
        ('reversed-source-slots',{'reverse':True},800,N,True),
        ('partly-visible-unknown',{},900,N,False),
        ('visible-unknown',{'spacer':20},800,K,False),
        ('other-principal-not-card',{'pose':'.card{position:static}'},800,K,False),
        ('translated-unknown-is-visible',{'pose':'.card::after{transform:translateY(-210px)}'},800,N,False),
        ('authored-absent-not-deferred',{'absent':True},800,N,False),
        ('shadowed-deferred',{'pose':'.card::after{box-shadow:0 -170px 10px black}'},800,N,False),
        ('transformed-card',{'pose':'.card{transform:translateY(-200px)}'},800,K,False),
    ):
        witness=execute(a,case(**opts),height,route)
        seen[name]=witness
        plain_opts={k:v for k,v in opts.items() if k not in ('pose','absent')}
        control=execute(a,case(image=False,**plain_opts),height)
        controls[name]=control
        if a.mode=='verify':
            assert control['exit']==0,(name,control)
            if can_frame:
                assert witness['exit']==0 and witness['svg_sha256']==control['svg_sha256'] and witness['actions']==control['actions'],(name,witness,control)
            else:
                assert witness['exit']==1 and not witness['stdout_bytes'],(name,witness)
    scrolled=execute(a,case(),800,N,scroll=140)
    assert scrolled['exit']==2 and scrolled['stderr'].startswith('usage: zig-styled-browser ') and not scrolled['stdout_bytes'] and not scrolled['wire'],scrolled
    seen["non-initial-scroll-no-image-lease"]=scrolled
    scenario=case(spacer=20)
    supplied=execute(a,scenario,800,"both",with_svg=True)
    markup=supplied.pop("native_svg",None)
    if a.chromium and markup:
        assert sha(a.chromium.read_bytes())==CHROME
        with sync_playwright() as pw:
            b=pw.chromium.launch(executable_path=a.chromium,chromium_sandbox=True,
                    args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
            assert b.new_browser_cdp_session().send("Browser.getVersion")["revision"]==REVISION
            wire,pixels_native=chrome(b,a.woff.read_bytes(),{},800,(),native_svg=markup)
            images=((ALT,(MIME,ALT_ART)),(K,(MIME,ART)),(N,(MIME_PNG,PNG_DATA)))
            _,pixels_chrome=chrome(b,a.woff.read_bytes(),scenario,800,images)
            b.close()
        samples=[]
        for point,color in (((32,60),(206,23,163)),((1236,60),(204,23,83))):
            native_pixel=rgba(pixels_native,point)
            chrome_pixel=rgba(pixels_chrome,point)
            samples.append({"xy":point,"expected":color,"native":native_pixel,"chromium":chrome_pixel})
            assert native_pixel==chrome_pixel==color,samples
        supplied["visible_paired_pixels"]=samples
        supplied["native_svg_broker"]=wire["requests"]
    seen["both-known-visible-old-owner"]=supplied
    if a.mode=="verify":
        assert supplied["exit"]==0 and len(supplied.get("visible_paired_pixels",()))==2,supplied
    print(json.dumps({'scope':'separate authored native closed grid/card input, not an original-page score',
          'native_sha256':sha(a.native.read_bytes()),'observed':seen,'geometry_controls':controls},indent=2,sort_keys=True))
if __name__=='__main__':main()
