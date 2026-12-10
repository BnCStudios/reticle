"""Exact native archived Mozilla replay. No live requests or library output."""
import argparse,contextlib,hashlib,http.server,json,os,re,struct,subprocess,tempfile,threading
from pathlib import Path
from html.parser import HTMLParser
from urllib.parse import urlsplit

p=argparse.ArgumentParser()
for key in ('native','original','css-pins','css-assets','font-wire','font-sfnt','font-assets','out'):
 p.add_argument('--'+key,type=Path,required=True)
p.add_argument('--stock-image-report',type=Path,required=True)
p.add_argument('--image-pins',type=Path,required=True)
p.add_argument('--image-assets',type=Path,required=True)
p.add_argument('--source-roster',type=Path,required=True)
p.add_argument('--html-image',action='append',default=[], help='Explicit src found on a unique original HTML img; requires publisher body provenance.')
p.add_argument('--native-arg',action='append',default=[])
a=p.parse_args()
sha=lambda b: hashlib.sha256(b).hexdigest()
origin='https://www.mozilla.org';doc='/en-US/';viewport=(1280,800)
manifest=json.loads(a.css_pins.read_bytes())
root=a.original.read_bytes();assert sha(root)==manifest['main_html_sha256']
css={};routes={doc:('text/html; charset=utf-8',200,root)}
for row in manifest['ordered_stylesheet_occurrences']:
 pin=row['known_pin'];path=urlsplit(row['url']).path
 raw=(a.css_assets/('asset-'+pin['sha256'])).read_bytes()
 assert len(raw)==pin['bytes'] and sha(raw)==pin['sha256']
 css[path]=pin['sha256'];routes[path]=('text/css; charset=utf-8',200,raw)
image_declarations={}
enriched=json.loads(a.stock_image_report.read_bytes())
assert enriched['document']==origin+doc and enriched['document_sha256']==sha(root)
assert enriched['sheets']=={origin+k:v for k,v in css.items()}
stock=next(r for r in enriched['views'] if r['viewport']==list(viewport) and r['image_policy']=='404')
stock_types={u:status for u,t,status in stock['responses'] if t=='image'}
computed={v for x in stock['css_images'] for value in x['urls'].values() for v in re.findall(r'https://www\.mozilla\.org[^"\s)]+',value)}
img_pins=json.loads(a.image_pins.read_bytes())
publish_roster={row['u']:row for row in json.loads(a.source_roster.read_bytes()) if row['state']=='url-hash-matched'}
# CSS-computed requests and real HTML src references are distinct origins
# of evidence. Never treat a failed HTML request as a missing proven asset.
class ExactImageSources(HTMLParser):
 def __init__(self):
  super().__init__(); self.sources=[]
 def handle_starttag(self,tag,attrs):
  if tag!='img': return
  source=[v for k,v in attrs if k=='src']
  if len(source)==1 and source[0] and not any(k=='srcset' for k,_ in attrs): self.sources.extend(source)
html=ExactImageSources()
if a.html_image:
 html.feed(root.decode('utf-8','strict'));html.close()
 assert len(set(a.html_image))==len(a.html_image)
 for u in a.html_image:
  assert html.sources.count(u)==1 and u in img_pins and u in publish_roster and img_pins[u]['mime']=='image/svg+xml'
  assert publish_roster[u]['bytes']<=8192
for url in sorted(computed | set(a.html_image)):
 u=urlsplit(url); assert 'https://'+u.netloc==origin and u.scheme=='https' and not u.query and not u.fragment
 code=200 if url in a.html_image else stock_types.get(url)
 if code==200:
  record=img_pins[url]; provenance=publish_roster[url]
  asset_name=Path(record['path']).name
  assert asset_name==record['path']
  data=(a.image_assets/asset_name).read_bytes()
  assert sha(data)==record['sha256']==provenance['sha256'] and len(data)==provenance['bytes']
  assert hashlib.md5(data).hexdigest()[:12]==provenance['md5prefix']
  routes[u.path]=(record['mime'],200,data)
  image_declarations[u.path]={'code':200,'mime':record['mime'],'sha256':record['sha256'],'bytes':len(data),
   'admitted_transport':record['mime']=='image/svg+xml' and len(data)<=8192}
 elif code in (404,410):
  routes[u.path]=('application/octet-stream',code,b'')
  image_declarations[u.path]={'code':code,'admitted_transport':True}
 else:
  image_declarations[u.path]={'code':code,'admitted_transport':False}
sfnts={x['url']: x for x in json.loads(a.font_sfnt.read_bytes())['results']}
models={
 'MozillaHeadline-Regular':('Mozilla Headline',400,False),'MozillaHeadline-SemiBold':('Mozilla Headline',600,False),
 'MozillaText-Regular':('Mozilla Text',400,False),'MozillaText-SemiBold':('Mozilla Text',600,False),
 'MozillaText-Bold':('Mozilla Text',700,False),'MozillaText-Italic':('Mozilla Text',400,True),
 'MozillaText-SemiBoldItalic':('Mozilla Text',600,True),'MozillaText-BoldItalic':('Mozilla Text',700,True),
}
flags=[]
for url,m in json.loads(a.font_wire.read_bytes()).items():
 asset=a.font_assets/Path(m['path']).name;tag=asset.name.removeprefix('font-').split('.')[0]
 family,weight,italic=models[tag]
 sf=sfnts[url];decoded=a.font_assets/'sfnt'/sf['sfnt_name']
 assert sha(asset.read_bytes())==m['sha256']==sf['woff2_sha256']
 assert sha(decoded.read_bytes())==sf['sfnt_sha256']
 flags+=['--capture-font-face-italic' if italic else '--capture-font-face',family,str(weight),urlsplit(url).path,m['sha256'],sf['sfnt_sha256'],str(asset.resolve()),str(decoded.resolve())]

@contextlib.contextmanager
def server():
 seen=[]
 class Handler(http.server.BaseHTTPRequestHandler):
  def log_message(self,*args):pass
  def do_GET(self):
   found=routes.get(self.path)
   kind,status,payload=found or ('application/octet-stream',403,b'')
   seen.append([self.path,status])
   self.send_response(status)
   self.send_header('Content-Type',kind);self.send_header('Content-Length',str(len(payload)))
   self.end_headers()
   self.wfile.write(payload)
 host=http.server.ThreadingHTTPServer(('127.0.0.1',0),Handler)
 thread=threading.Thread(target=host.serve_forever,daemon=True);thread.start()
 try:yield host.server_port,seen
 finally:host.shutdown();host.server_close();thread.join()

args=['--document-path',doc,'--capture-origin',origin,'--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','1280','800']
for path in css:args+=['--capture-sheet',path]
args+=flags+['--capture-unavailable-local-font','Helvetica Neue','622a3a201e5fb9d3e2863e9968bcda82c4665315b68650358e3925c9ef0bc117']+a.native_arg
a.out.mkdir(exist_ok=False,parents=True)
if image_declarations:
 digest=hashlib.sha256(b'offline-css-image-capture/v1\0')
 for field in (origin.encode(),doc.encode(),root,*(routes[k][2] for k in css)):
  digest.update(struct.pack('<Q',len(field)));digest.update(field)
 args+=['--capture-image-input',digest.hexdigest()]
 for route,row in image_declarations.items():
  if not row['admitted_transport']:continue
  if row['code']==200:
   args+=['--expect-image-svg',route,row['sha256'],str(row['bytes'])]
  else:
   args+=['--expect-image-unavailable',route]
with server() as (port,seen),tempfile.TemporaryDirectory(prefix='exact-mozilla-native-') as temp:
 env={'HOME':temp,'PATH':'/usr/bin:/bin','LC_ALL':'C.UTF-8'}
 with tempfile.TemporaryFile() as spool:
  run=subprocess.run([str(a.native.resolve()),str(port),*args],stdin=subprocess.DEVNULL,stdout=spool,stderr=subprocess.PIPE,env=env,cwd=temp,timeout=60)
  spool.seek(0);data=spool.read(32*1024*1024+1)
 assert [doc,200] in seen and all([path,200] in seen for path in css),seen
 if run.returncode:
  assert not data
 else:
  snap=json.loads(data);assert (snap['viewport']['width'],snap['viewport']['height'])==viewport
  (a.out/'native.svg').write_text(snap['svg'])
 info=dict(computed_image_evidence={p:x for p,x in image_declarations.items() if origin+p in computed},html_image_evidence={p:x for p,x in image_declarations.items() if origin+p in a.html_image},stock_png_sha256=stock["png_sha256"],binary=sha(a.native.read_bytes()),document_sha256=sha(root),css=css,exit=run.returncode,stdout=len(data),stderr=run.stderr.decode(),wire=seen)
 (a.out/'report.json').write_text(json.dumps(info,indent=2)+'\n')
 print(info['stderr'])
