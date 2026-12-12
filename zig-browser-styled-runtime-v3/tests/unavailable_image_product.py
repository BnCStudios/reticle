"""Compare digest-bound unavailable image layout through the shipping CLI."""
from pathlib import Path
from PIL import Image
from io import BytesIO
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from threading import Thread
from playwright.sync_api import sync_playwright
import argparse,hashlib,json,os,subprocess,tempfile
p=argparse.ArgumentParser()
p.add_argument('--renderer',type=Path,required=True)
p.add_argument('--measure',action='store_true',help='Observe the previous build without requiring candidate passes')
p.add_argument('--chromium',type=Path,required=True)
p.add_argument('--output',type=Path,required=True)
a=p.parse_args()
sha=lambda v:hashlib.sha256(v).hexdigest()
chrome=a.chromium
assert sha(chrome.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
W,H=80,52
origin='https://missing-image.test'
html_path='/'
css_path='/a.css'
img_path='/missing.svg'
prefix='<!doctype html><html><head><link rel="stylesheet" href="/a.css"></head><body><div class="before"></div>'
suffix='<div class="after"></div></body></html>'
image='<img src="/missing.svg" width="14" height="14" alt="">'
style='html,body{margin:0}body{background:rgb(35 92 104)}img{display:block}.before{height:3px;background:rgb(20 28 40)}.after{height:4px;background:rgb(214 180 36)}'
cases=[
  ('empty404',image,style,404,False,True),
  ('empty410',image,style,410,False,True),
  ('alternate',image.replace('alt=""','alt="icon"'),style,404,False,False),
  ('absent-alt',image.replace(' alt=""',''),style,404,False,False),
  ('wider-fallback',image.replace('="14"','="18"'),style,404,False,False),
  ('override-css-size',image,style+'img{width:18px;height:18px}',404,False,False),
  ('background-ink',image,style+'img{background:red}',404,False,False),
  ('uncaptured-source',image.replace('/missing.svg','/other.svg'),style,404,False,False),
  ('nonmissing-response',image,style,200,False,False),
  ('wrong-doc-digest',image,style,404,True,False),
  ('nested-owned-group','<div>'+image+'</div>',style,404,False,False),
]
def transcript(body,css):
 h=hashlib.sha256(b'offline-css-image-capture/v1\0')
 for s in (origin.encode(),html_path.encode(),body,css):h.update(len(s).to_bytes(8,'little'));h.update(s)
 return h.hexdigest()
out=[]
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path=str(chrome.resolve()),chromium_sandbox=True)
 ctx=b.new_context(viewport={'width':W,'height':H},offline=True,service_workers='block',java_script_enabled=False,device_scale_factor=1)
 page=ctx.new_page()
 served=[]
 def route(r):
  path=r.request.url[len(origin):]
  if path not in held:return r.abort()
  served.append(path)
  code,kind,body=held[path]
  r.fulfill(status=code,content_type=kind,body=body)
 ctx.route('**/*',route)
 class Handler(BaseHTTPRequestHandler):
  def log_message(self,*x):pass
  def do_GET(self):
   native_frames.append(self.path)
   status,kind,response=held.get(self.path,(404,'text/plain',b''))
   self.send_response(status);self.send_header('Content-Type',kind);self.send_header('Content-Length',str(len(response)));self.send_header('Connection','close')
   self.end_headers()
   self.wfile.write(response)
 with ThreadingHTTPServer(('127.0.0.1',0),Handler) as server:
  thread=Thread(target=server.serve_forever,daemon=True);thread.start()
  for name,inner,css,status,wrong,supported in cases:
   doc=(prefix+inner+suffix).encode(); css=css.encode()
   held={html_path:(200,'text/html',doc),css_path:(200,'text/css',css),img_path:(status,'image/svg+xml',b'')}
   native_frames=[]
   result={}
   if supported:
    served.clear()
    assert page.goto(origin+'/',wait_until='load').ok
    assert served==[html_path,css_path,img_path],served
    geometry=page.evaluate("""()=>{let r=document.querySelector('img').getBoundingClientRect(),a=document.querySelector('.after').getBoundingClientRect();return [r.x,r.y,r.width,r.height,a.y]}""")
    assert geometry==[0,3,14,14,17],geometry
    im=Image.open(BytesIO(page.screenshot())).convert('RGB')
    rgb=im.tobytes()
    assert im.getpixel((7,7))==(35,92,104) and im.getpixel((7,17))==(214,180,36)
    result.update(chrome=sha(rgb),geometry=geometry)
   opts=[str(a.renderer.resolve()),str(server.server_port),'--document-path','/','--capture-origin',origin,'--capture-sheet',css_path,
         '--capture-image-input','0'*64 if wrong else transcript(doc,css),'--expect-image-unavailable',img_path,
         '--certify-static','--fixed-first-frame','--standards-body-flow','--viewport',str(W),str(H)]
   with tempfile.TemporaryDirectory() as t:
    q=subprocess.run(opts,timeout=15,cwd=t,capture_output=True,env={'PATH':'/usr/bin:/bin','HOME':t,'LC_ALL':'C.UTF-8'})
    actual=None
    if q.returncode:
     assert not q.stdout
    else:
     frame=json.loads(q.stdout); f=Path(t)/'f.svg'; o=Path(t)/'f.png'
     f.write_text(frame['svg'])
     subprocess.run(['/usr/bin/inkscape',str(f),'--batch-process','--export-area-page','--export-type=png',f'--export-filename={o}'],check=True,capture_output=True,timeout=10)
     actual=sha(Image.open(o).convert('RGB').tobytes())
    assert native_frames==[html_path,css_path] if wrong else native_frames==[html_path,css_path,img_path],(name,native_frames,q.stderr)
    if not a.measure:
     assert (q.returncode!=0)==(not supported),(name,q.stderr,q.stdout[:200])
     if supported:assert actual==result['chrome'],(name,actual,result)
    out.append(dict(case=name,html=sha(doc),css=sha(css),native=actual,exit=q.returncode,error=q.stderr.decode().strip(),requests=native_frames,**result))
  server.shutdown()
  thread.join()
 b.close()
a.output.write_text(json.dumps({'renderer':sha(a.renderer.read_bytes()),'cases':out},indent=2)+'\n')
print([(x['case'],x['exit'],x['native']==x.get('chrome') if 'chrome' in x else x['native'] is None) for x in out])
