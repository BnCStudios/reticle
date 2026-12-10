import argparse,hashlib,json,subprocess
from pathlib import Path
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
from threading import Thread
DOC="/docs/5.3/examples/dashboard/"
ROUTES={
 DOC:("new-dashboard.html","text/html","d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"),
 "/docs/5.3/dist/css/bootstrap.min.css":("bootstrap.min.css","text/css","9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"),
 DOC+"dashboard.css":("dashboard.css","text/css","36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d")
}
p=argparse.ArgumentParser()
for k in ("archive","binary"): p.add_argument("--"+k,type=Path,required=True)
a=p.parse_args()
sha=lambda raw:hashlib.sha256(raw).hexdigest()
pinned={k:(a.archive/v[0]).read_bytes() for k,v in ROUTES.items()}
assert all(sha(b)==ROUTES[k][2] for k,b in pinned.items())
seen=[]
class Server(BaseHTTPRequestHandler):
 def log_message(self,*args):pass
 def do_GET(self):
  seen.append(self.path)
  if self.path not in pinned: self.send_error(404);return
  b=pinned[self.path]
  self.send_response(200); self.send_header("Content-Type",ROUTES[self.path][1]); self.send_header("Content-Length",str(len(b)));self.send_header("Connection","close");self.end_headers();self.wfile.write(b)
server=ThreadingHTTPServer(("127.0.0.1",0),Server);Thread(target=server.serve_forever,daemon=True).start()
try:
 opts=["--certify-static","--fixed-first-frame","--standards-body-flow","--viewport","1280","800","--document-path",DOC,"--capture-origin","https://getbootstrap.com"]
 for u in pinned:
  if u!=DOC:opts.extend(["--capture-sheet",u])
 r=subprocess.run([a.binary,str(server.server_port),*opts],capture_output=True,timeout=25)
finally:
 server.shutdown();server.server_close()
assert seen==list(pinned)
print(json.dumps(dict(binary_sha256=sha(a.binary.read_bytes()),exit=r.returncode,stderr=r.stderr.decode(),stdout_bytes=len(r.stdout),requests=seen,options=opts,asset_sha256={u:sha(raw) for u,raw in pinned.items()}),indent=2))
