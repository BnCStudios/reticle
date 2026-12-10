"""Exact native archived Mozilla replay. No live requests or library output."""
import argparse,contextlib,hashlib,http.server,json,os,struct,subprocess,tempfile,threading
from pathlib import Path
from urllib.parse import urlsplit

p=argparse.ArgumentParser()
for key in ('native','original','css-pins','css-assets','font-wire','font-sfnt','font-assets','out'):
 p.add_argument('--'+key,type=Path,required=True)
p.add_argument('--broker-evidence',type=Path)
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
broker_paths=[]
if a.broker_evidence:
 b=json.loads(a.broker_evidence.read_bytes())
 assert b['sha256']==sha(root) and b['sheets']=={origin+k:v for k,v in css.items()}
 for r in b['css_eligible_404']:
  u=urlsplit(r['url']);assert u.scheme=='https' and u.netloc==urlsplit(origin).netloc and not u.query and not u.fragment
  assert [r['url'],'image',404] in b['wire']
  routes[u.path]=('application/octet-stream',404,b'')
  broker_paths.append(u.path)
sfnts={x['url']: x for x in json.loads(a.font_sfnt.read_bytes())['results']}
models={
 'MozillaHeadline-Regular':('Mozilla Headline',400,False),'MozillaHeadline-SemiBold':('Mozilla Headline',600,False),
 'MozillaText-Regular':('Mozilla Text',400,False),'MozillaText-SemiBold':('Mozilla Text',600,False),
 'MozillaText-Bold':('Mozilla Text',700,False),'MozillaText-Italic':('Mozilla Text',400,True),
 'MozillaText-SemiBoldItalic':('Mozilla Text',600,True),'MozillaText-BoldItalic':('Mozilla Text',700,True),
}
flags=[]
for url,m in json.loads(a.font_wire.read_bytes()).items():
 asset=Path(m['path']);tag=asset.name.removeprefix('font-').split('.')[0]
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
if broker_paths:
 digest=hashlib.sha256(b'offline-css-image-capture/v1\0')
 for field in (origin.encode(),doc.encode(),root,*(routes[k][2] for k in css)):
  digest.update(struct.pack('<Q',len(field)));digest.update(field)
 args+=['--capture-image-input',digest.hexdigest()]
 for route in broker_paths:args+=['--expect-image-unavailable',route]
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
 info=dict(binary=sha(a.native.read_bytes()),document_sha256=sha(root),css=css,exit=run.returncode,stdout=len(data),stderr=run.stderr.decode(),wire=seen)
 (a.out/'report.json').write_text(json.dumps(info,indent=2)+'\n')
 print(info['stderr'])
