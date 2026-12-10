#!/usr/bin/env python3
from argparse import ArgumentParser
from collections import Counter
from contextlib import contextmanager
import hashlib,io,json,os,subprocess,tempfile,threading
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

from PIL import Image,ImageChops
from playwright.sync_api import sync_playwright

P=ArgumentParser()
P.add_argument('--workspace',type=Path,default=Path.cwd())
P.add_argument('--asset-dir',type=Path,required=True)
P.add_argument('--renderer',type=Path,required=True)
P.add_argument('--out',type=Path,required=True)
P.add_argument('--exact-only',action='store_true')
a=P.parse_args()
a.out.mkdir(exist_ok=True,parents=True)
sha=lambda b:hashlib.sha256(b).hexdigest()
boundary=lambda x:len(x).to_bytes(8,'little')+x
exe=next((a.workspace/'chromium-reference-local').rglob('chrome-headless-shell-linux64/chrome-headless-shell'))
pinned='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert sha(exe.read_bytes())==pinned
origin='https://react.dev';doc='/';cssroute='/_next/static/css/60bf68a92a5cf55a.css'
react=a.workspace/'site-comparison-v17/working-inputs/react.html'
css_sha='06357322880878857a585dd29a81d8d3d7f32875f39532d903d39557d1c96c45'
html=react.read_bytes();css=(a.asset_dir/('asset-'+css_sha)).read_bytes()
assert sha(html)=='8c7b2b5af57ffa1a660a40b44e04fca442818526017c85353ff3be82f7c0287e'
assert sha(css)==css_sha
roster=['/images/home/videos/'+leaf for leaf in ('documentary.webp','rethinking.jpg','rn.jpg','hooks.jpg','rsc.jpg')] + ['/images/meta-gradient.png']
fonts=['/usr/share/fonts/truetype/'+f for f in ('noto/NotoSans-Regular.ttf','noto/NotoSans-Bold.ttf','liberation/LiberationMono-Regular.ttf','dejavu/DejaVuSansMono.ttf')]
record={'renderer_sha256':sha(a.renderer.read_bytes()),'chromium_sha256':pinned}

def transcript(o,d,h,sheets):
 return sha(b'offline-css-image-capture/v1\0'+b''.join(boundary(x) for x in [o.encode(),d.encode(),h,*sheets]))

@contextmanager
def host(routes):
 log=[]
 class Handler(BaseHTTPRequestHandler):
  def log_message(self,*args):pass
  def do_GET(self):
   log.append(self.path)
   status,mime,body=routes.get(self.path,(404,'text/plain',b''))
   self.send_response(status)
   self.send_header('Content-Type',mime)
   self.send_header('Content-Length',str(len(body)))
   self.send_header('Connection','close')
   if status==302:self.send_header('Location','/never-follow.svg')
   self.end_headers()
   self.wfile.write(body)
 h=ThreadingHTTPServer(('127.0.0.1',0),Handler)
 t=threading.Thread(target=h.serve_forever,daemon=True);t.start()
 try:yield h.server_port,log
 finally:h.shutdown();h.server_close();t.join()

def native(o,d,route_bodies,allow,viewport,proof=True,forged=False,stock=False,change=None):
 h=route_bodies[d][2]
 sheets=[(r,v[2]) for r,v in route_bodies.items() if v[1].startswith('text/css')]
 digest=transcript(o,d,h,[v for _,v in sheets])
 if forged:digest=('1' if digest[0]!='1' else '2')+digest[1:]
 if change:
  route_bodies=dict(route_bodies)
  k=d if change=='html' else sheets[0][0]
  status,mime,body=route_bodies[k];route_bodies[k]=(status,mime,body+b' ')

 with host(route_bodies) as (port,seen),tempfile.TemporaryDirectory(prefix='bg-capture-') as home:
  opts=[str(a.renderer.resolve()),str(port),'--document-path',d,'--capture-origin',o,'--viewport',*map(str,viewport),'--certify-static','--fixed-first-frame','--standards-body-flow']
  if stock:opts+=['--capture-react-stock-fonts',*fonts]
  for r,_ in sheets:opts+=['--capture-sheet',r]
  if proof:
   opts+=['--capture-image-input',digest]
   for r in allow:opts+=['--expect-image-unavailable',r]
  q=subprocess.run(opts,stdin=subprocess.DEVNULL,capture_output=True,timeout=60,env={'HOME':home,'PATH':'/usr/bin:/bin','LC_ALL':'C.UTF-8'})
  assert not q.returncode or not q.stdout
  receipt=dict(requests=list(seen),exit=q.returncode,stdout_bytes=len(q.stdout),stderr=q.stderr.decode('utf8','replace'),transcript=digest)
  if q.returncode:return receipt,None
  j=json.loads(q.stdout); svg=Path(home)/'native.svg'; dst=Path(home)/'native.png';svg.write_text(j['svg'])
  subprocess.run(['/usr/bin/inkscape',str(svg),'--batch-process','--export-area-page','--export-type=png',f'--export-filename={dst}'],capture_output=True,check=True,timeout=15)
  return receipt,dst.read_bytes()

react_routes={doc:(200,'text/html; charset=utf-8',html),cssroute:(200,'text/css',css)}
exact_routes={**react_routes,**{r:(404,'image/webp' if r.endswith('.webp') else 'image/png' if r.endswith('.png') else 'image/jpeg',b'') for r in roster}}
result,native_png=native(origin,doc,exact_routes,roster,(1280,800),stock=True)
if native_png is not None:(a.out/'native-original-react.png').write_bytes(native_png)
record['exact_native']={**result,'html':sha(html),'css':sha(css)}
print('EXACT',result,flush=True)

def context(b,v):
 return b.new_context(viewport={'width':v[0],'height':v[1]},device_scale_factor=1,
  offline=True,java_script_enabled=False,service_workers='block',locale='en-US',color_scheme='light')

def assets_router(o,routes,requests,outcomes,abort_images=False):
 def handle(q):
  u=q.request.url; u0=urlsplit(u)
  if q.request.method!='GET' or (u0.scheme+'://'+u0.netloc)!=o or u0.query or u0.fragment:
   outcomes.append(dict(url=u,type=q.request.resource_type,status='blocked'));q.abort();return
  path=u0.path
  known=routes.get(path)
  if known is None and q.request.resource_type=='image':
   known=(404,'text/plain',b'')
  if known is None:
   outcomes.append(dict(url=u,type=q.request.resource_type,status='blocked'));q.abort();return
  status,mime,data=known
  requests.append(path)
  outcomes.append(dict(url=u,type=q.request.resource_type,status='aborted' if abort_images and status==404 else status))
  if abort_images and status==404:q.abort();return
  q.fulfill(status=status,headers={'Content-Type':mime},body=data)
 return handle

with sync_playwright() as pw:
 with pw.chromium.launch(executable_path=str(exe),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as browser:
  checks=[]
  for abort in [False,True]:
   with context(browser,(1280,800)) as c:
    requested=[];outcomes=[]
    c.route('**/*',assets_router(origin,exact_routes,requested,outcomes,abort))
    page=c.new_page();assert page.goto(origin,wait_until='networkidle').ok
    png=page.screenshot(type='png',animations='disabled')
    request_count=Counter((x['type'],x['status']) for x in outcomes)
    bg=page.evaluate(r"""()=>[...document.querySelectorAll('*')].flatMap(e=>[null,'::before','::after'].flatMap(pseudo=>{
      const s=getComputedStyle(e,pseudo);
      if(!s.backgroundImage.includes('url(') || (pseudo&&s.content==='none')) return [];
      const r=e.getBoundingClientRect();
      return Array.from(s.backgroundImage.matchAll(/url\("?(https?:[^"\)]+)"?\)/g)).map(m=>({
        url:m[1],pseudo,rect:[r.x,r.y,r.width,r.height],computed:s.backgroundImage,
        view:r.x<innerWidth&&r.right>0&&r.y<innerHeight&&r.bottom>0&&r.width>0&&r.height>0}));
    }));""")
    requested_paths={x['url'] for x in outcomes if x['type']=='image' and x['status'] in (404,'aborted')}
    active_css_routes={urlsplit(x['url']).path for x in bg if x['url'] in requested_paths}
    assert set(roster)==active_css_routes,(active_css_routes,roster)
    g=dict(mode='abort' if abort else 'empty-404',requests=outcomes,computed_backgrounds=bg,valid_enrolled_routes=sorted(active_css_routes),png_sha256=sha(png),rgb_sha256=sha(Image.open(io.BytesIO(png)).convert('RGB').tobytes()))
    checks.append(g)
  assert checks[0]['rgb_sha256']==checks[1]['rgb_sha256']
  record['exact_chromium']=checks
  if not a.exact_only:
   O='https://image-capture.test';C='/control.css'; R='/stamp.svg';Z='/other.svg'
   svg=b"<svg xmlns='http://www.w3.org/2000/svg' width='20' height='20' viewBox='0 0 20 20'><path fill='#00cc44' d='M0 0H20V20H0Z'/></svg>"
   escaped=svg.decode().replace('#','%23').replace('<','%3C').replace('>','%3E')
   data=f'url("data:image/svg+xml,{escaped}")'
   root=f'url({R})'
   common=b'html,body,div{margin:0;padding:0}#v{width:80px;height:40px;background-color:#baccde;background-size:20px 20px;background-repeat:no-repeat;background-position:0 0}'
   defs=[
    ('empty-404',root,404,b'',True,False,[R],True),
    ('empty-410',f'url("{R}")',410,b'',True,False,[R],True),
    ('winning-missing-cannot-resurrect-earlier-data-svg',data+';}#v{background-image:'+root,404,b'',True,False,[R],True),
    ('available-data-svg',data,404,b'',False,False,[],True),
    ('portable-unavailable-unproved',root,404,b'',False,False,[],False),
    ('known-available-200-cannot-be-claimed-missing',root,200,svg,True,False,[R],False),
    ('non-empty-404-cannot-be-claimed-missing',root,404,svg,True,False,[R],False),
    ('redirect-never-followed',root,302,b'',True,False,[R],False),
    ('unlisted-winning-path',f'url({Z})',404,b'',True,False,[R],False),
    ('wrong-source-never-probes',root,404,b'',True,True,[R],False),
    ('changed-html-never-probes',root,404,b'',True,False,[R],False),
    ('changed-css-never-probes',root,404,b'',True,False,[R],False),
    ('two-winning-nodes-one-status-probe',root,404,b'',True,False,[R],True),
    ('opaque-network-path-held','url(//image-capture.test/stamp.svg)',404,b'',False,False,[],False),
    ('foreign-url-held','url(https://example.invalid/stamp.svg)',404,b'',False,False,[],False),
    ('encoded-path-held','url(/st%61mp.svg)',404,b'',False,False,[],False),
    ('unsupported-layer-list-held',root+','+data,404,b'',True,False,[R],False),
   ]
   controls=[]
   for name,value,status,asset_bytes,proof,forged,allow,expected in defs:
    route_data={'/':(200,'text/html; charset=utf-8',b'<!doctype html><html><head><link rel=stylesheet href=/control.css></head><body><div id=v></div></body></html>'),
       C:(200,'text/css',common+b'#v{background-image:'+value.encode()+b'}'),R:(status,'image/svg+xml',asset_bytes)}
    if name=='two-winning-nodes-one-status-probe':
     route_data['/']=(200,'text/html; charset=utf-8',route_data['/'][2].replace(b'</body>',b'<div style="width:80px;height:40px;background-image:url(/stamp.svg);background-color:#baccde"></div></body>'))
    v=(320,180)
    with context(browser,v) as c:
     observed=[]; request=[]
     c.route('**/*',assets_router(O,route_data,request,observed))
     p=c.new_page();p.goto(O+'/',wait_until='networkidle')
     png=p.screenshot(type='png',animations='disabled')
     winner=p.locator('#v').evaluate('el=>getComputedStyle(el).backgroundImage')
    change='html' if name.startswith('changed-html') else 'css' if name.startswith('changed-css') else None
    row,raw=native(O,'/',route_data,allow,v,proof,forged,change=change)
    row.update(id=name,chromium_winner=winner,expected_frame=expected)
    assert '/never-follow.svg' not in row['requests']
    if forged or change:assert R not in row['requests']
    if name=='two-winning-nodes-one-status-probe':assert row['requests'].count(R)==1
    if expected:
     assert row['exit']==0,(name,row)
     x=Image.open(io.BytesIO(raw)).convert('RGB');y=Image.open(io.BytesIO(png)).convert('RGB')
     row['different_pixels']=sum(px!=(0,0,0) for px in ImageChops.difference(x,y).get_flattened_data())
     assert row['different_pixels']==0,(name,row)
    else:
     assert row['exit']!=0 and row['stdout_bytes']==0,(name,row)
    controls.append(row);print(name,row['exit'],row.get('different_pixels'),row['requests'],row['stderr'].splitlines()[-1:] or '',flush=True)
   record['controls']=controls
(a.out/'report.json').write_text(json.dumps(record,indent=2)+'\n')
