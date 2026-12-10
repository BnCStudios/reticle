from pathlib import Path
import argparse,subprocess,hashlib,json,tempfile
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
from threading import Thread
from playwright.sync_api import sync_playwright
from PIL import Image
from route_pins import DOC,ROUTES,sha
D=Path(__file__).parent
p=argparse.ArgumentParser()
for k in ('archive','baseline','candidate','chromium'):p.add_argument('--'+k,type=Path,required=True)
a=p.parse_args()
pinned={k:(a.archive/v[0]).read_bytes() for k,v in ROUTES.items()}
assert all(sha(b)==ROUTES[k][2] for k,b in pinned.items())
seen=[]
class Server(BaseHTTPRequestHandler):
 def log_message(self,*args):pass
 def do_GET(self):
  seen.append(self.path)
  if self.path not in pinned: self.send_error(404);return
  b=pinned[self.path]
  self.send_response(200); self.send_header('Content-Type',ROUTES[self.path][1]); self.send_header('Content-Length',str(len(b)));self.send_header('Connection','close');self.end_headers();self.wfile.write(b)
def invoke(port,bin):
 seen.clear()
 opts=['--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','1280','800',
       '--document-path',DOC,'--capture-origin','https://getbootstrap.com']
 for u in pinned:
  if u!=DOC:opts.extend(['--capture-sheet',u])
 r=subprocess.run([bin,str(port),*opts],capture_output=True,timeout=25)
 if r.stdout: (D/(bin.parent.name+'-dashboard.native.json')).write_bytes(r.stdout)
 return dict(binary_sha256=sha(bin.read_bytes()),exit=r.returncode,stderr=r.stderr.decode(),stdout_bytes=len(r.stdout),requests=seen[:],options=opts)
server=ThreadingHTTPServer(('127.0.0.1',0),Server);Thread(target=server.serve_forever,daemon=True).start()
try:
 baseline=invoke(server.server_port,a.baseline); candidate=invoke(server.server_port,a.candidate)
finally:server.shutdown();server.server_close()
assert baseline['requests']==candidate['requests'] and set(candidate['requests'])==set(pinned), (baseline,candidate)
out={'baseline':baseline,'candidate':candidate,'asset_sha256':{u:sha(raw) for u,raw in pinned.items()}}

tag='::-webkit-search-decoration,::-webkit-color-swatch-wrapper,::-webkit-file-upload-button,::file-selector-button'
def control(body, selector=tag, fixed=True):
 raw=f'<!doctype html><link rel=stylesheet href=/local.css><div></div>{body}'
 sheet=f'body{{background:#ffffff}}div{{color:#343434;width:40px;height:16px;background:#0a4a76}}{selector}{{cursor:pointer;filter:grayscale(1)}}'
 class Control(BaseHTTPRequestHandler):
  def log_message(self,*args):pass
  def do_GET(self):
   pair={'/fixture':(raw,'text/html'),'/local.css':(sheet,'text/css')}.get(self.path)
   if not pair:self.send_error(404);return
   data,content_type=pair[0].encode(),pair[1]
   self.send_response(200);self.send_header('Content-Type',content_type);self.send_header('Content-Length',str(len(data)));self.send_header('Connection','close');self.end_headers();self.wfile.write(data)
 srv=ThreadingHTTPServer(('127.0.0.1',0),Control);Thread(target=srv.serve_forever,daemon=True).start()
 flags=[str(srv.server_port),'--certify-static','--standards-body-flow','--viewport','160','100']
 if fixed:flags.append('--fixed-first-frame')
 try:r=subprocess.run([a.candidate,*flags],capture_output=True,timeout=10)
 finally:srv.shutdown();srv.server_close()
 return (raw,sheet),r
good,r=control('')
assert r.returncode==0,r.stderr
no_spin,base=control('','.never-matches')
assert base.returncode==0,base.stderr
g=json.loads(r.stdout);b=json.loads(base.stdout)
assert g['svg']==b['svg']
neg=[
 ('search','<input type=search>',tag,True),
 ('encoded',"<input type='se&#97;rch'>",tag,True),
 ('duplicate','<input type=text type=search>',tag,True),
 ('uppercase','<input type=SEARCH>',tag,True),
 ('non-input','<div type=search></div>',tag,True),
 ('autofocus','<input type=text autofocus>',tag,True),
 ('mutable','',tag,False),
 ('mixed-live','<div></div>',tag+',div',True),
 ('color','<input type=color>',tag,True),
 ('file','<input type=file>',tag,True),
 ('file-case','<input type=FILE>',tag,True),
 ('color-encoded',"<input type='c&#111;lor'>",tag,True),
 ('file-encoded',"<input type='f&#105;le'>",tag,True),
 ('unlisted','','::-webkit-unlisted-control',True),
]
negative={}
for label,body,sel,fixed in neg:
 _,r=control(body,sel,fixed)
 negative[label]=dict(exit=r.returncode,stdout_bytes=len(r.stdout),stderr=r.stderr.decode())
 assert r.returncode!=0 and not r.stdout,negative[label]
with tempfile.TemporaryDirectory() as t:
 t=Path(t);s=t/'paint.svg';s.write_text(g['svg']);png=t/'paint.png'
 subprocess.run(['/usr/bin/inkscape',str(s),'--batch-process','--export-area-page','--export-width=160','--export-height=100',f'--export-filename={png}'],check=True,capture_output=True,timeout=10)
 with sync_playwright() as w:
  chrome=w.chromium.launch(executable_path=str(a.chromium),headless=True,chromium_sandbox=True)
  ctx=chrome.new_context(offline=True,java_script_enabled=False,service_workers='block',viewport={'width':160,'height':100})
  def local(r):
   if r.request.url=='https://fixture.invalid/fixture':r.fulfill(status=200,content_type='text/html',body=good[0])
   elif r.request.url=='https://fixture.invalid/local.css':r.fulfill(status=200,content_type='text/css',body=good[1])
   else:r.abort()
  ctx.route('**/*',local);pg=ctx.new_page();assert pg.goto('https://fixture.invalid/fixture',wait_until='load').ok
  cr=t/'chrome.png';pg.screenshot(path=cr);chrome.close()
 left=Image.open(cr).convert('RGB'); right=Image.open(png).convert('RGB')
 assert left.size==right.size and left.tobytes()==right.tobytes()
 out['authored_reference_rgb_sha256']=sha(left.tobytes())
out['authored_refusals']=negative
print(json.dumps(out,indent=2))
