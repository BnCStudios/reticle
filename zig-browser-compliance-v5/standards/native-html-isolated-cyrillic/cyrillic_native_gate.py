"""Shipping HTTP/paint gate for exact authored source; obtain candidate separately."""
from pathlib import Path
from xml.etree import ElementTree as ET
from threading import Thread
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from cyrillic_frame_reference import ROUTES, sha, FONT
import argparse, json, re, subprocess

ROOT=Path(__file__).resolve().parent
REF=json.loads((ROOT/'chromium-cyrillic.json').read_text())['cases']
assert all(sha(ROUTES[k])==v['sha256'] for k,v in REF.items())
POS={'/late-real-zhe','/same-utf8-zhe','/right-aligned-zhe','/russian-zhe','/serbian-zhe'}
SVG='{http://www.w3.org/2000/svg}'
class Handler(BaseHTTPRequestHandler):
 def do_GET(self):
    raw=ROUTES.get(self.path)
    if raw is None:self.send_error(404);return
    self.send_response(200)
    self.send_header('Content-Type','text/html')
    self.send_header('Content-Length',str(len(raw)))
    self.end_headers();self.wfile.write(raw)
 def log_message(self,*_):pass

def run(baseline,candidate,selected=None):
 server=ThreadingHTTPServer(('127.0.0.1',0),Handler)
 Thread(target=server.serve_forever,daemon=True).start()
 res={}
 try:
  for route,ref in REF.items():
   if selected is not None and route!=selected:continue
   res[route]={}
   for name,binary in [('baseline',baseline),('candidate',candidate)]:
    if binary is None:continue
    child=subprocess.run([str(binary),str(server.server_port),'--document-path',route,
       '--http-html-bytes','--certify-static','--fixed-first-frame','--standards-body-flow',
       '--font-regular',str(FONT),'--viewport','192','96'],capture_output=True,timeout=10)
    err=child.stderr.decode()
    m=re.search(r'HTML byte input: (\S+) via (\S+); (\d+) response bytes, (\d+) UTF-8 bytes',err)
    assert m and int(m[3])==len(ROUTES[route]),(name,route,err)
    assert m[1].lower()==ref['encoding'].lower(),(name,route,m[1])
    row={'encoding':m[1],'failed_as':err.strip().splitlines()[-1] if child.returncode else None}
    if child.returncode:
       assert child.stdout==b'',(name,route,err)
       if name=='candidate':assert route not in POS,(route,row)
    else:
       assert name=='candidate' and route in POS,(name,route)
       native=json.loads(child.stdout)
       parsed=ET.fromstring(native['svg'])
       paths=[e for e in parsed.iter(SVG+'path') if e.get('id')=='nu1-463' and e.get('d')]
       uses=[e for e in parsed.iter(SVG+'use') if e.get('data-kind')=='trusted-glyph']
       assert len(paths)==len(uses)==1 and uses[0].get('href')=='#nu1-463',(name,route)
       assert native['typography']=='trusted-noto-cyrl-isolated-unhinted/1',(name,route,native.get('typography'))
       x=float(re.match(r'translate\(([-0-9.]+)',uses[0].get('transform')).group(1))
       assert abs(x-ref['inkBox'][0])<=1e-5,(route,x,ref['inkBox'][0])
       row.update(glyph=463,x=x,svg_sha=sha(native['svg'].encode()),document_sha=native['certificate']['document_sha256'])
       raw=ROUTES[route]
       expected=raw.decode('cp1251' if m[1]=='windows-1251' else 'utf8').encode()
       assert row['document_sha']==sha(expected)
       if route=='/right-aligned-zhe':
         # Known 100px content width at x=8, real last-edge endpoint; no
         # use of the nominal hmtx-to-px conversion in this measurement.
         assert abs(108-x-12.015625)<=1e-5
    res[route][name]=row
 finally:server.shutdown();server.server_close()
 return res

if __name__=='__main__':
 ap=argparse.ArgumentParser();ap.add_argument('--baseline',type=Path,required=True);ap.add_argument('--candidate',type=Path)
 ap.add_argument('--route',choices=sorted(REF));a=ap.parse_args()
 print(json.dumps(run(a.baseline.resolve(),a.candidate.resolve() if a.candidate else None,a.route),indent=2))
