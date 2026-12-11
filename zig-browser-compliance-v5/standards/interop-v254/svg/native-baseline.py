from pathlib import Path
from http.server import HTTPServer,BaseHTTPRequestHandler
import hashlib,json,os,subprocess,sys,threading,tempfile
d=Path(__file__).parent
renderer=Path(sys.argv[1]).resolve(strict=True)
rows=[]
for file in ['owned-groups.html']:
    body=(d/file).read_bytes()
    seen=[]
    class Static(BaseHTTPRequestHandler):
        def log_message(self,*unused): pass
        def do_GET(self):
            seen.append(self.path)
            self.send_response(200 if self.path=="/" else 404)
            self.send_header('Content-Type','text/html')
            self.send_header('Content-Length',str(len(body) if self.path=="/" else 0))
            self.end_headers()
            if self.path=="/": self.wfile.write(body)
    server=HTTPServer(("127.0.0.1",0),Static)
    t=threading.Thread(target=server.serve_forever)
    t.start()
    try:
        with tempfile.TemporaryDirectory(dir=d) as temp:
            q=subprocess.run([str(renderer),str(server.server_port),'--document-path','/','--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','120','100',
                '--font-regular','/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf','--font-bold','/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf'],
                cwd=temp,env={'PATH':'/usr/bin:/bin','HOME':temp,'LC_ALL':'C.UTF-8'},stdin=subprocess.DEVNULL,capture_output=True,timeout=10)
        assert seen==['/'],(seen,q.returncode,q.stderr.decode())
    finally:
        server.shutdown();server.server_close();t.join()
    row=dict(file=file,html_sha=hashlib.sha256(body).hexdigest(),width=120,requests=seen,exit=q.returncode,bytes=len(q.stdout),stderr=q.stderr.decode())
    if q.returncode==0: row["snapshot"]=json.loads(q.stdout)
    rows.append(row)
print(json.dumps(dict(renderer_sha256=hashlib.sha256(renderer.read_bytes()).hexdigest(),rows=rows),indent=2))
