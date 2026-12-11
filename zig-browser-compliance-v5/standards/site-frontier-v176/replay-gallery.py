from PIL import Image,ImageChops
from io import BytesIO
import json,hashlib,pathlib,subprocess,threading,http.server,sys,re
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright
BIN,C=map(pathlib.Path,sys.argv[1:]); SHA=lambda b:hashlib.sha256(b).hexdigest()
assert SHA(C.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
base='''body{margin:0;background:#fff}
main{position:relative;box-sizing:border-box;width:100%;max-width:1440px;margin:0 auto;padding:0 24px}
.before{height:25px;margin:0 0 13px;background:#abc}
.gallery{display:grid;grid-template-columns:minmax(0,1fr);row-gap:32px;column-gap:12px;margin:19px 0 21px;background:#eee}
.tile{height:39px;background:#349}.tile+ .tile{height:47px;background:#384}.tile:nth-child(3){height:27px;background:#943}
.after{height:17px;margin:15px 0 0;background:#942}
@media(min-width:768px){.gallery{grid-template-columns:repeat(2,minmax(0,1fr))}}
@media(min-width:1312px){.gallery{grid-template-columns:repeat(12,minmax(0,1fr));column-gap:16px}.tile{grid-column:auto/span 6}}'''
source=b'<!doctype html><html lang=en-US><link rel=stylesheet href="/fixture.css"><body><main><div class=before></div><div class=gallery><div class=tile></div><div class=tile></div><div class=tile></div></div><div class=after></div></main></body></html>'
q="""()=>Array.from(document.querySelectorAll('main,main div')).map(e=>{const r=e.getBoundingClientRect();return [e.className||e.localName,[r.x,r.y,r.width,r.height].map(n=>Math.round(n*64))]})"""
routes={}; out={}
class H(http.server.BaseHTTPRequestHandler):
 def log_message(self,*a):pass
 def do_GET(self):
  status=200 if self.path in routes else 404
  mime,body=routes.get(self.path,('text/plain',b''))
  self.send_response(status);self.send_header('Content-Type',mime);self.send_header('Content-Length',str(len(body)));self.end_headers();self.wfile.write(body)
host=http.server.ThreadingHTTPServer(('127.0.0.1',0),H);threading.Thread(target=host.serve_forever,daemon=True).start()
origin='https://capture.example';doc='/test'
with sync_playwright() as pw:
 br=pw.chromium.launch(executable_path=str(C),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 tests=[(str(w),w,'') for w in [360,767,768,769,1024,1280,1311,1312,1440,1536]]
 tests += [('static',768,'main{position:static}'),('sibling-collapse',1280,'.before{margin-bottom:29px}.after{margin-top:33px}'),('fit-width',1280,'main{width:auto;padding:0 37px;max-width:1112px}'),('offset-hold',1280,'main{top:1px}'),('negative-gap-hold',1280,'.gallery{margin-top:-4px}'),('transform-hold',1280,'main{transform:translateX(1px)}'),('contain-hold',1280,'main{contain:layout}')]
 for name,width,override in tests:
  sheet=(base+override).encode();routes={doc:('text/html',source),'/fixture.css':('text/css',sheet)}
  ctx=br.new_context(offline=True,java_script_enabled=False,viewport={'width':width,'height':360},service_workers='block')
  def serve(r):
   u=urlsplit(r.request.url); path=u.path; item=routes.get(path)
   if u.netloc!='capture.example' or u.scheme!='https' or item is None: r.abort();return
   mime,bytes=item; r.fulfill(status=200,content_type=mime,body=bytes)
  ctx.route('**/*',serve);p=ctx.new_page();assert p.goto(origin+doc,wait_until='networkidle').ok
  geom=p.evaluate(q); rgb=p.screenshot()
  native=subprocess.run([str(BIN),str(host.server_port),'--document-path',doc,'--capture-origin',origin,'--capture-sheet','/fixture.css','--certify-static','--fixed-first-frame','--standards-body-flow','--viewport',str(width),'360'],capture_output=True)
  case={'chromium':geom,'png_sha256':SHA(rgb),'native_return':native.returncode,'native_err':native.stderr.decode().splitlines(),'native_stdout_bytes':len(native.stdout)}
  if native.returncode==0:
   payload=json.loads(native.stdout);svg=payload['svg'];case['actions']=len(payload['actions'])
   case['rects']=[line for line in svg.splitlines() if re.search(r'fill="#(aabbcc|eeeeee|333399|338844|994433|994422)"',line)]
   svg_page=ctx.new_page()
   svg_page.route(origin+'/native.svg',lambda r:r.fulfill(status=200,content_type='image/svg+xml',body=svg))
   svg_page.goto(origin+'/native.svg')
   native_png=svg_page.screenshot()
   delta=ImageChops.difference(Image.open(BytesIO(native_png)).convert('RGB'),Image.open(BytesIO(rgb)).convert('RGB'))
   case['rgb_delta_bbox']=delta.getbbox()
   case['rgb_delta_pixels']=width*360-delta.getcolors(width*360).__getitem__(next(i for i,x in enumerate(delta.getcolors(width*360)) if x[1]==(0,0,0)))[0] if delta.getbbox() else 0
  out[name]=case;ctx.close()
 br.close()
host.shutdown()
print(json.dumps(out,indent=2))
