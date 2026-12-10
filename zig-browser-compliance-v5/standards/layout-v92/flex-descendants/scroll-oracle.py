import argparse,hashlib,importlib.util,json
from pathlib import Path
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
for n in ('archive','chromium','output'):p.add_argument('--'+n,required=True,type=Path)
a=p.parse_args()
z=importlib.util.spec_from_file_location('archive',a.archive/'replay.py');arc=importlib.util.module_from_spec(z);z.loader.exec_module(arc)
assets={k:(a.archive/v[0]).read_bytes() for k,v in arc.FILES.items()}
assert all(hashlib.sha256(v).hexdigest()==arc.FILES[k][2] for k,v in assets.items())
assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()==arc.CHROME_SHA
req=[]
def route(r):
 u=urlsplit(r.request.url)
 if u.scheme=='https' and u.netloc=='getbootstrap.com' and not u.query and u.path in assets:
  req.append(u.path);r.fulfill(status=200,body=assets[u.path],content_type=arc.FILES[u.path][1])
 else:r.abort()
script=r"""()=> Object.fromEntries(['.sidebar','#sidebarMenu','.offcanvas-header','.offcanvas-body','.offcanvas-body > ul','.offcanvas-body .nav-link','.container-fluid>.row>main'].map(sel=>{const e=document.querySelector(sel),r=e.getBoundingClientRect(),s=getComputedStyle(e);const keys=['display','position','visibility','overflowX','overflowY','fontSize','flexGrow','flexBasis','flexShrink','flexDirection','alignSelf','alignItems','width','height','maxWidth','minWidth','marginTop','marginBottom','marginLeft','paddingLeft','paddingRight','borderLeftWidth','top','bottom','backgroundColor'];return [sel,{extents:{scrollWidth:e.scrollWidth,clientWidth:e.clientWidth,scrollHeight:e.scrollHeight,clientHeight:e.clientHeight,offsetWidth:e.offsetWidth,offsetHeight:e.offsetHeight},children:[...e.children].map(n=>{const b=n.getBoundingClientRect(),k=getComputedStyle(n);return {tag:n.localName,classes:n.getAttribute('class'),rect:[b.x,b.y,b.width,b.height].map(x=>Math.round(x*64)),display:k.display,position:k.position};}),box:[r.x,r.y,r.width,r.height].map(x=>Math.round(x*64)),styles:Object.fromEntries(keys.map(k=>[k,s[k]]))}]}))"""
rows=[]
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
 for w in [375,767,768,991,992,1280,1440]:
  c=b.new_context(viewport={'width':w,'height':800},device_scale_factor=1,java_script_enabled=False,offline=True,service_workers='block',color_scheme='light')
  c.route('**/*',route);page=c.new_page();req.clear()
  assert page.goto(arc.BASE+arc.DOC,wait_until='load').ok
  png=hashlib.sha256(page.screenshot()).hexdigest()
  assert sorted(req)==sorted(assets)
  if w==1280:assert png=='50d2db99beeb0d499a17b2b87abb1550a6ce668c46e0e6a104c2c18e11bf6cf6'
  rows.append(dict(width=w,png=png,geometry=page.evaluate(script),requests=req[:]))
  c.close()
 b.close()
a.output.write_text(json.dumps(dict(pin=arc.CHROME_SHA,rows=rows),indent=2)+'\n')
for r in rows:
 print(r['width'],[(k,v['box'],v['styles']['position'],v['styles']['display'],v['styles']['visibility']) for k,v in r['geometry'].items() if 'sidebarMenu' in k or 'offcanvas-body'==k[1:]])
