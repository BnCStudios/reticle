"""Pinned scripts-off Ahem inline-block text and baseline oracle; optional native runtime."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import subprocess
import tempfile
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser()
for name in ("chromium","ahem-css","ahem-font","report"):
    p.add_argument("--"+name,required=True,type=Path)
p.add_argument("--native",type=Path)
a=p.parse_args()
def digest(path):return sha256(path.read_bytes()).hexdigest()
assert digest(a.chromium)=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
assert digest(a.ahem_css)=="5d8b9526d7be573871022125d5ec44f4893e4d851c26ab3fb6df44219422111c"
assert digest(a.ahem_font)=="b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448"
src=Path(__file__).with_name("inline-child-text-ahem.html").read_bytes()
doc="https://inline-child.test"
routes={"":("text/html",src),"/fonts/ahem.css":("text/css",a.ahem_css.read_bytes()),"/fonts/Ahem.ttf":("font/ttf",a.ahem_font.read_bytes())}
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
      args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    ctx=browser.new_context(offline=True,java_script_enabled=False,service_workers="block",
        viewport={"width":128,"height":128},device_scale_factor=1)
    received=[]
    def fulfill(route):
        u=route.request.url.rstrip("/")
        if not u.startswith(doc) or u[len(doc):] not in routes:
            route.abort()
            return
        mime, data=routes[u[len(doc):]]
        received.append(u[len(doc):])
        route.fulfill(status=200,content_type=mime,body=data,headers={
          "Content-Security-Policy":"default-src 'none'; style-src 'self' 'unsafe-inline'; font-src 'self'"})
    ctx.route("**/*",fulfill)
    page=ctx.new_page()
    assert page.goto(doc+"/").ok
    assert page.evaluate("async()=>{await document.fonts.ready;return document.fonts.check('10px Ahem')}")
    geom=page.evaluate("""()=>Array.from(document.querySelectorAll('#row,#words,#empty,#after')).map(e=>{
      let z=e.getBoundingClientRect();return [z.x,z.y,z.width,z.height];})""")
    chrome=Image.open(BytesIO(page.screenshot())).convert("RGB")
    # Separate diagnostic: zero-size baseline marker fits after the final
    # word, requiring no text or box-size edit on the main oracle frame.
    marker=page.evaluate("""()=>{const e=document.createElement('i');e.style.cssText='display:inline-block;width:0;height:0';
      document.querySelector('#words').append(e); return {x:e.getBoundingClientRect().left,y:e.getBoundingClientRect().top,
          atomTop:document.querySelector('#words').getBoundingClientRect().top};}""")
    assert marker["y"]-marker["atomTop"] == 43, (marker,geom)
    assert geom == [[0,0,90,52],[0,0,30,52],[40,25,30,18],[0,52,12,10]],geom
    assert sorted(received)==sorted(routes),received
    ctx.close(); browser.close()
r={"fixture_sha256":sha256(src).hexdigest(),"chromium_sha256":digest(a.chromium),"pin":{"ahem_css":digest(a.ahem_css),"ahem_font":digest(a.ahem_font)},
   "geometry":geom,"separate_last_baseline_marker":marker,"chromium_rgb_sha256":sha256(chrome.tobytes()).hexdigest()}
if a.native:
    run=subprocess.run([str(a.native.resolve()),"snapshot","--certify-static","--standards-body-flow","--viewport","128","128",
        "--font-regular","/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf","--font-bold","/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",
        "--wpt-ahem-css",str(a.ahem_css.resolve()),"--wpt-ahem-font",str(a.ahem_font.resolve())],
        input=src,capture_output=True,timeout=10)
    r["native"]={"renderer_sha256":digest(a.native),"exit":run.returncode,"bytes":len(run.stdout),"stderr":run.stderr.decode()}
    if run.returncode==0:
        with tempfile.TemporaryDirectory() as t:
            t=Path(t)
            (t/"native.svg").write_text(json.loads(run.stdout)["svg"])
            subprocess.run(["inkscape",str(t/"native.svg"),"--export-area-page","--export-width=128","--export-height=128",
                f"--export-filename={t/'native.png'}"],check=True,capture_output=True)
            native=Image.open(t/"native.png").convert("RGB")
            r["native"].update(rgb_sha256=sha256(native.tobytes()).hexdigest(),
                differing_pixels=sum(any(px) for px in ImageChops.difference(chrome,native).getdata()))
a.report.write_text(json.dumps(r,indent=2)+"\n")
if a.native and (r["native"]["exit"] or r["native"].get("differing_pixels")!=0):raise SystemExit(1)
