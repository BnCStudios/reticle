import argparse,hashlib,importlib.util,json,subprocess
from pathlib import Path
from urllib.parse import urlsplit
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
for n in ('archive','chromium','renderer','output'):p.add_argument('--'+n,required=True,type=Path)
p.add_argument('--baseline',type=Path)
p.add_argument('--font-regular',type=Path,required=True)
p.add_argument('--font-bold',type=Path,required=True)
a=p.parse_args()
z=importlib.util.spec_from_file_location('archive',a.archive/'replay.py'); archive=importlib.util.module_from_spec(z); z.loader.exec_module(archive)
def sha(b): return hashlib.sha256(b).hexdigest()
assets={k:(a.archive/v[0]).read_bytes() for k,v in archive.FILES.items()}
assert all(sha(v)==archive.FILES[k][2] for k,v in assets.items())
assert sha(a.chromium.read_bytes())==archive.CHROME_SHA
assert sha(a.font_regular.read_bytes())=='89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d'
assert sha(a.font_bold.read_bytes())=='e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5'
served=[]
def route(r):
 u=urlsplit(r.request.url)
 if u.scheme=='https' and u.netloc=='getbootstrap.com' and not u.query and u.path in assets:
  served.append(u.path); r.fulfill(status=200,body=assets[u.path],content_type=archive.FILES[u.path][1])
 else:r.abort()
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
 c=b.new_context(viewport={'width':1280,'height':800},device_scale_factor=1,java_script_enabled=False,offline=True,service_workers='block',color_scheme='light')
 c.route('**/*',route)
 page=c.new_page(); assert page.goto(archive.BASE+archive.DOC,wait_until='load').ok
 png=sha(page.screenshot())
 assert sorted(served)==sorted(assets) and png=='50d2db99beeb0d499a17b2b87abb1550a6ce668c46e0e6a104c2c18e11bf6cf6'
 geom=page.evaluate("""()=>Object.fromEntries(['header.navbar','header.navbar a','header.navbar+div'].map(s=>{const n=document.querySelector(s),b=n.getBoundingClientRect(),c=getComputedStyle(n);return [s,{position:c.position,display:c.display,rect:[b.x,b.y,b.width,b.height].map(n=>Math.round(n*64))}]}))""")
 c.close(); b.close()
def native(exe):
 requests=[]
 class Handler(BaseHTTPRequestHandler):
  def log_message(self,*args):pass
  def do_GET(self):
   requests.append(self.path)
   if self.path not in assets:self.send_error(404);return
   self.send_response(200)
   self.send_header('Connection','close')
   self.send_header('Content-Type',archive.FILES[self.path][1])
   self.send_header('Content-Length',str(len(assets[self.path])))
   self.end_headers(); self.wfile.write(assets[self.path])
 s=ThreadingHTTPServer(('127.0.0.1',0),Handler)
 t=Thread(target=s.serve_forever,daemon=True);t.start()
 args=['--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','1280','800','--document-path',archive.DOC,'--capture-origin',archive.BASE,'--font-regular',str(a.font_regular.resolve()),'--font-bold',str(a.font_bold.resolve())]
 for path in assets:
  if path!=archive.DOC:args+=['--capture-sheet',path]
 try:r=subprocess.run([str(exe.resolve()),str(s.server_port),*args],capture_output=True,timeout=40)
 finally:s.shutdown();s.server_close();t.join()
 assert sorted(requests)==sorted(assets),requests
 if r.returncode:assert not r.stdout
 return dict(binary=sha(exe.read_bytes()),exit=r.returncode,bytes=len(r.stdout),requests=requests,stderr=r.stderr.decode())
result=dict(host_font_sha256={'regular':sha(a.font_regular.read_bytes()),'bold':sha(a.font_bold.read_bytes())},resource={k:sha(v) for k,v in assets.items()},chromium=dict(hash=png,viewport=[1280,800],geometry=geom,requests=served),native=native(a.renderer))
if a.baseline:result['baseline']=native(a.baseline)
a.output.write_text(json.dumps(result,indent=2)+'\n')
print(result['native'])
