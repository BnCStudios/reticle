"""Native published known-picture anchor, with optional authored pending successor comparison."""
import argparse,hashlib,http.server,io,json,select,struct,subprocess,threading
from pathlib import Path
from contextlib import contextmanager
from PIL import Image
ORIGIN="https://responsive-fixture.invalid"
DOC="/fixture";CSS_PATH="/owned.css";SELECT="/selected.png"; OTHER="/unselected-a.png"; FALLBACK="/fallback.jpg"
HTML=f"""<!doctype html><html><head><title>Ordered picture</title><link rel="stylesheet" href="{CSS_PATH}"></head><body><div class="marker"></div><div class="spacer"></div><main><div class="grid"><div class="item"><div class="holder"><picture><source media="(max-width: 1311px)" type="image/png" width="1400" height="700" srcset="{SELECT} 800w" sizes="680px"><source media="(min-width: 1312px)" type="image/png" width="1400" height="1120" srcset="{OTHER} 800w" sizes="680px"><img src="{FALLBACK}" srcset="{FALLBACK} 800w" sizes="680px" width="1400" height="1120" loading="lazy" alt="Fixture"></picture></div></div><div class="item"><div class="cell"></div></div></div></main></body></html>""".encode()
CSS=b"""body {margin:0; background-color:#fff}
.marker{display:block;width:72px;height:24px;background-color:#d21d7d}
.spacer{display:block;height:1100px}
main{display:block}
.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));column-gap:12px}
.item{position:relative;display:flex;flex-direction:column}
.holder{display:block;order:1}
.cell{height:12px}
img{display:block;max-width:100%;height:auto}
"""
buf=io.BytesIO(); Image.new("RGBA",(800,400),(132,23,56,255)).save(buf,format="PNG",optimize=True)
PNG=buf.getvalue()
def sha(b):return hashlib.sha256(b).hexdigest()
def transcript(html=None, css=None):
 h=hashlib.sha256(b"offline-css-image-capture/v1\0")
 for raw in (ORIGIN.encode(),DOC.encode(),html or HTML,css or CSS):h.update(struct.pack("<Q",len(raw)));h.update(raw)
 return h.hexdigest()
@contextmanager
def serve(hold, css=CSS):
 got=threading.Event(); go=threading.Event(); wire=[]
 class Handler(http.server.BaseHTTPRequestHandler):
  def log_message(self,*_):pass
  def do_GET(self):
   wire.append((self.path,self.headers.get("Accept")))
   if self.path==DOC: body,mime=HTML,"text/html"
   elif self.path==CSS_PATH: body,mime=css,"text/css"
   elif self.path==SELECT:
    got.set()
    if hold: go.wait(5)
    body,mime=PNG,"image/png"
   elif self.path=="/favicon.ico":
    self.send_response(404);self.send_header("Content-Length","0");self.end_headers();return
   else: raise AssertionError(self.path)
   self.send_response(200);self.send_header("Content-Type",mime);self.send_header("Content-Length",str(len(body)));self.end_headers()
   try:self.wfile.write(body)
   except BrokenPipeError:pass
 with http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
  worker=threading.Thread(target=server.serve_forever,kwargs={"poll_interval":.03},daemon=True);worker.start()
  try:yield server.server_address[1],got,go,wire
  finally:go.set();server.shutdown();worker.join(2)
def base(exe,port,height,css=CSS):
 return [str(exe),str(port),"--document-path",DOC,"--capture-origin",ORIGIN,"--capture-sheet",CSS_PATH,"--certify-static","--fixed-first-frame","--standards-body-flow","--viewport","1280",str(height),"--capture-image-input",transcript(css=css)]
p=argparse.ArgumentParser(description=__doc__)
p.add_argument("--native",type=Path,required=True)
p.add_argument("--pending",action="store_true")
p.add_argument("--chromium",type=Path)
opts=p.parse_args()
results=[]
for height in (800,1000):
 with serve(False) as (port,_,_,wire):
  cli=base(opts.native,port,height)+["--expect-picture-png-geometry",SELECT,sha(PNG),str(len(PNG)),"800","400"]
  r=subprocess.run(cli,capture_output=True,timeout=9)
  assert r.returncode==0,(r.returncode,r.stderr)
  terminal=json.loads(r.stdout)
  assert [x for x,_ in wire]==[DOC,CSS_PATH,SELECT],wire
 row={"height":height,"ordinary_rgba_fixture":True,"body_sha256":sha(HTML),"capture_sha256":transcript(),"svg_sha":sha(terminal["svg"].encode())}
 if opts.pending:
  with serve(True) as (port,got,go,wire), subprocess.Popen(base(opts.native,port,height)+["--trace-responsive-lease",SELECT],stdout=subprocess.PIPE,stderr=subprocess.PIPE) as proc:
   try:
    assert select.select([proc.stdout],[],[],5)[0]
    first=proc.stdout.readline()
    assert first,proc.stderr.read().decode()
    sample=json.loads(first)
    assert sample["state"]=="in_flight_aperture" and sample["reserve_is_fallback"]
    assert got.wait(.25) and not go.is_set() and wire[-1]==(SELECT,"image/*") and len(wire)==3,wire
    assert sample["svg"]==terminal["svg"]
    go.set()
    out,err=proc.communicate(timeout=6)
    event=json.loads(out)
    assert proc.returncode==0 and event["state"]=="blocked" and "svg" not in event,(out,err)
    assert sample["lease_sha256"]==event["lease_sha256"]
    row["pending_matches_known_aperture"]=True
   finally:
    if proc.poll() is None:proc.kill();proc.wait(2)
  negatives={}
  for label,stylesheet,route in (
       ("visible",CSS.replace(b"1100px",b"50px"),SELECT),
       ("bound-touch",CSS.replace(b"1100px",str(height-24).encode()+b"px"),SELECT),
       ("unselected-media",CSS,OTHER),
       ("fallback-is-not-chosen",CSS,FALLBACK)):
   with serve(False,stylesheet) as (port,_,_,wire):
    run=subprocess.run(base(opts.native,port,height,stylesheet)+["--trace-responsive-lease",route],capture_output=True,timeout=8)
    assert run.returncode and not run.stdout and [key for key,val in wire]==[DOC,CSS_PATH],(label,wire,run.stderr)
    negatives[label]=run.stderr.decode().strip()
  row["atomic_negative_controls"]=negatives
 if opts.chromium:
  from playwright.sync_api import sync_playwright
  with sync_playwright() as manager,serve(True) as (port,got,go,wire):
   browser=manager.chromium.launch(executable_path=opts.chromium,chromium_sandbox=True,args=["--disable-background-networking"])
   try:
    page=browser.new_page(viewport={"width":1280,"height":height},device_scale_factor=1)
    page.goto(f"http://127.0.0.1:{port}{DOC}",wait_until="domcontentloaded"); assert got.wait(4)
    def dimensions():
     return page.locator("img").evaluate("(img)=>[img.offsetLeft,img.getBoundingClientRect().y,img.offsetWidth,img.offsetHeight,img.complete,img.naturalWidth]")
    before=dimensions(); rust=page.screenshot()
    assert before==[0,1124,634,317,False,0],before
    go.set();page.wait_for_function("document.images[0].complete && document.images[0].naturalWidth===680")
    after=dimensions()
    assert after[:4]==before[:4] and rust==page.screenshot()
    assert [p for p,m in wire if p!="/favicon.ico"]==[DOC,CSS_PATH,SELECT],wire
    from PIL import ImageChops
    from base64 import b64encode
    native_view=browser.new_page(viewport={"width":1280,"height":height},device_scale_factor=1,offline=True)
    native_view.goto("data:image/svg+xml;base64,"+b64encode(terminal["svg"].encode()).decode())
    native_rgb=Image.open(io.BytesIO(native_view.screenshot())).convert("RGB")
    chromium_rgb=Image.open(io.BytesIO(rust)).convert("RGB")
    assert ImageChops.difference(native_rgb,chromium_rgb).getbbox() is None
    row["chromium_before_after"]=[before,after]
    row["native_and_chromium_whole_rgb_exact"]=True
   finally:
    browser.close()
 results.append(row)
print(json.dumps(results,indent=2,sort_keys=True))
