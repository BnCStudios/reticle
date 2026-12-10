from pathlib import Path
import argparse,subprocess,hashlib,json
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
from threading import Thread
from route_pins import DOC,ROUTES,sha
p=argparse.ArgumentParser()
for k in ("archive","binary"): p.add_argument("--"+k,type=Path,required=True)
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
server=ThreadingHTTPServer(('127.0.0.1',0),Server);Thread(target=server.serve_forever,daemon=True).start()
try:
 opts=['--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','1280','800',
       '--document-path',DOC,'--capture-origin','https://getbootstrap.com']
 for u in pinned:
  if u!=DOC:opts.extend(['--capture-sheet',u])
 r=subprocess.run([a.binary,str(server.server_port),*opts],capture_output=True,timeout=25)
finally:
 server.shutdown();server.server_close()
assert seen==list(pinned)
print(json.dumps(dict(binary_sha256=sha(a.binary.read_bytes()),exit=r.returncode,stderr=r.stderr.decode(),stdout_bytes=len(r.stdout),requests=seen,options=opts,asset_sha256={u:sha(raw) for u,raw in pinned.items()}),indent=2))
