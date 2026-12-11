import argparse,json,subprocess,threading
from hashlib import sha256
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
p=argparse.ArgumentParser()
for k in ('html','css','renderer','out'):p.add_argument('--'+k,type=Path,required=True)
a=p.parse_args()
doc='/examples/webgl_geometry_cube.html';sheet='/examples/main.css'
html,css=a.html.read_bytes(),a.css.read_bytes()
hd,sd=sha256(html).hexdigest(),sha256(css).hexdigest()
assert hd=='022a3727ba58f70020ab9a48ac27d510e4881426f75db6d5838f044e1ed18430'
assert sd=='57bbd270f4befef0dc767537cd803c30cab549f84aac1bbe86c748520bdfc3fe'
routes={doc:('text/html',html),sheet:('text/css',css)}
out={}
for group,args,expected,error in [
 ('legacy',['--scripted'],[doc],'UnsupportedExternalStylesheet'),
 ('sealed',['--captured-scripted','https://threejs.org',hd,'main.css',sd],[doc,sheet],'UnboundScriptedStartup'),
]:
 hit=[]
 class Replay(BaseHTTPRequestHandler):
  def log_message(self,*_):pass
  def do_GET(self):
   hit.append(self.path)
   if self.path not in routes:
    self.send_error(404)
    return
   mime,data=routes[self.path]
   self.send_response(200)
   self.send_header('Content-Length',str(len(data))); self.send_header('Content-Type',mime);self.end_headers()
   self.wfile.write(data)
 with ThreadingHTTPServer(('127.0.0.1',0),Replay) as srv:
  t=threading.Thread(target=srv.serve_forever,daemon=True);t.start()
  try:
   q=subprocess.run([str(a.renderer.resolve()),str(srv.server_port),'--document-path',doc,*args],stdin=subprocess.DEVNULL,capture_output=True,timeout=20)
  finally:
   srv.shutdown();t.join()
 diag=q.stderr.decode()
 assert q.returncode==1 and not q.stdout and hit==expected and error in diag,(group,q.returncode,len(q.stdout),hit,diag)
 out[group]=dict(exit=q.returncode,stdout_bytes=len(q.stdout),requests=hit,diag=diag)
a.out.write_text(json.dumps({'scope':'Unchanged archived Three.js inputs. Exact CSS bytes authenticated before module/startup hold; no JS startup or page output.', 'renderer_sha256':sha256(a.renderer.read_bytes()).hexdigest(),'html_sha256':hd,'css_sha256':sd,'observed':out},indent=2)+'\n')
