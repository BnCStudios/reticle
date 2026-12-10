import hashlib, json, subprocess, sys, threading
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
D=Path(__file__).resolve().parent
P="/docs/5.3/examples/dashboard/"
H={
 P:("new-dashboard.html","text/html","d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"),
 "/docs/5.3/dist/css/bootstrap.min.css":("bootstrap.min.css","text/css","9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"),
 P+"dashboard.css":("dashboard.css","text/css","36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d"),
}
for name, _, digest in H.values():
    assert hashlib.sha256((D/name).read_bytes()).hexdigest()==digest
for cli in sys.argv[1:]:
    req=[]
    class ExactCapture(BaseHTTPRequestHandler):
        def log_message(self,*a): pass
        def do_GET(self):
            req.append(self.path)
            if self.path not in H:
                self.send_error(404); return
            name,kind,_=H[self.path]; data=(D/name).read_bytes()
            self.send_response(200)
            self.send_header("Content-Type",kind)
            self.send_header("Content-Length",str(len(data)))
            self.end_headers()
            self.wfile.write(data)
    with ThreadingHTTPServer(("127.0.0.1",0),ExactCapture) as server:
        t=threading.Thread(target=server.serve_forever,daemon=True)
        t.start()
        try:
            r=subprocess.run([cli,str(server.server_port),"--document-path",P,"--capture-origin","https://getbootstrap.com","--capture-sheet","/docs/5.3/dist/css/bootstrap.min.css","--capture-sheet",P+"dashboard.css","--certify-static","--fixed-first-frame","--standards-body-flow","--viewport","1280","800"],capture_output=True,timeout=30)
        finally:
            server.shutdown();t.join()
    print(json.dumps({"renderer_sha256":hashlib.sha256(Path(cli).read_bytes()).hexdigest(),"requests":req,"exit_code":r.returncode,"stdout_bytes":len(r.stdout),"stderr":r.stderr.decode()}))
