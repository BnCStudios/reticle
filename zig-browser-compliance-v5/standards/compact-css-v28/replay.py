"""Frozen public Dashboard, JavaScript off, exact routes only, no online fallback."""
import argparse
import base64
import hashlib
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
from threading import Thread
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright

D=Path(__file__).resolve().parent
BASE="https://getbootstrap.com"
DOC="/docs/5.3/examples/dashboard/"
FILES={
    DOC:("new-dashboard.html","text/html; charset=UTF-8","d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"),
    "/docs/5.3/dist/css/bootstrap.min.css":("bootstrap.min.css","text/css; charset=UTF-8","9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"),
    DOC+"dashboard.css":("dashboard.css","text/css; charset=UTF-8","36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d"),
}
CHROME_SHA="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"

def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def run(args):
    body={k:(D/v[0]).read_bytes() for k,v in FILES.items()}
    assert all(sha(body[k])==v[2] for k,v in FILES.items())
    assert sha(args.chromium.read_bytes())==CHROME_SHA
    sri=b"sha384-"+base64.b64encode(hashlib.sha384(body["/docs/5.3/dist/css/bootstrap.min.css"]).digest())
    assert b'integrity="'+sri+b'"' in body[DOC]
    replay=[]

    def intercept(route):
        url=route.request.url
        s=urlsplit(url)
        if s.scheme=="https" and s.netloc=="getbootstrap.com" and s.path in body and not s.query:
            replay.append(("served",s.path))
            route.fulfill(status=200,content_type=FILES[s.path][1],body=body[s.path])
        else:
            replay.append(("blocked",url))
            route.abort()
    obs=[]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(args.chromium),chromium_sandbox=True,
          args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        for n in (1,2):
            replay.clear()
            ctx=browser.new_context(viewport={"width":1280,"height":800},device_scale_factor=1,
              service_workers="block",java_script_enabled=False,color_scheme="light",offline=True)
            ctx.route("**/*",intercept)
            p=ctx.new_page()
            response=p.goto(BASE+DOC,wait_until="load")
            assert response.ok
            px=p.screenshot(path=str(D/f"chromium-scripts-off-{n}.png"),timeout=5000)
            landmarks=p.evaluate("""() => {
                const obs = sel => {const e=document.querySelector(sel);const r=e.getBoundingClientRect();
                    const s=getComputedStyle(e);return {rect:[r.x,r.y,r.width,r.height],display:s.display,
                    color:s.color,font:s.fontFamily,background:s.backgroundColor,color_scheme:s.colorScheme};};
                return {header:obs("header"),sidebar:obs("#sidebarMenu"),table:obs("table"),
                canvas:obs("canvas"),sheets:[...document.styleSheets].map(sheet=>sheet.href),
                title:document.title,dark_theme_count:document.querySelectorAll('[data-bs-theme="dark"]').length};
            }""")
            served=[x[1] for x in replay if x[0]=="served"]
            assert set(served)==set(body) and len(served)==len(body)
            assert all(BASE+k in landmarks["sheets"] for k in body if k!=DOC)
            obs.append(dict(sha256=sha(px),landmarks=landmarks,requests=replay[:]))
            ctx.close()
        browser.close()
    assert obs[0]["landmarks"]==obs[1]["landmarks"] and obs[0]["sha256"]==obs[1]["sha256"]
    local=[]
    class Server(BaseHTTPRequestHandler):
        def log_message(self,*args):
            pass
        def do_GET(self):
            local.append(self.path)
            # Exact path serving only; no arbitrary forwarding.
            key=self.path
            if key not in body:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Connection","close")
            self.send_header("Content-Type",FILES[key][1])
            self.send_header("Content-Length",str(len(body[key])))
            self.end_headers()
            self.wfile.write(body[key])
    server=ThreadingHTTPServer(("127.0.0.1",0),Server)
    t=Thread(target=server.serve_forever,daemon=True)
    t.start()
    try:
        r=subprocess.run([str(args.native),str(server.server_port),"--document-path",DOC,"--certify-static","--viewport","1280","800"],capture_output=True,timeout=8)
    finally:
        server.shutdown()
        server.server_close()
        t.join()
    # Do not manufacture an image or hide the candidate's result.
    if r.returncode:
        assert not r.stdout
    else:
        (D/"native-snapshot.json").write_bytes(r.stdout)
    result={"scope":"Fresh fetch of public HTML and linked CSS; original archived HTML hash is identical, previous CSS bodies are absent. Scripts off, assets outside this exact set aborted. Both preserve the original document and stylesheet paths; Zig uses a literal loopback origin.",
      "resources":{BASE+k:{"length":len(body[k]),"sha256":sha(body[k]),"content_type":v[1]} for k,v in FILES.items()},
      "primary_css_html_sri_matches":True,"chromium":{"sha256":CHROME_SHA,"replays":obs},
      "native":{"sha256":sha(args.native.read_bytes()),"exit":r.returncode,"stderr":r.stderr.decode(),"requests":local}}
    (D/"observations.json").write_text(json.dumps(result,indent=2)+"\n")
    print(json.dumps(result["native"]))

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=lambda p:Path(p).resolve(),required=True)
    p.add_argument("--native",type=lambda p:Path(p).resolve(),required=True)
    run(p.parse_args())
