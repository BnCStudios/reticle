#!/usr/bin/env python3
"""Bounded exact capture attribute admission through native HTTP and Chromium."""
import argparse
import io
import json
import threading
import subprocess
import tempfile
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
from playwright.sync_api import sync_playwright
from PIL import Image
import replay

PATH="/styles.css"
CSS=b'''html,body{margin:0} .hidden{display:none} a {display:block;width:80px;height:50px;background:red}
a[href="https://elsewhere.invalid/?x=y"]{background:green}'''
MIME={"html":"text/html; charset=utf-8","css":"text/css; charset=utf-8"}

def document(count,href=True):
    # 8 distinct attrs per template node; eight repeated attribute keys across
    # distinct nodes must not alias the later real href.
    fillers=(b'<i class=hidden data-a=1 data-b=1 data-c=1 data-d=1 data-e=1 data-f=1 data-g=1></i>' * count)
    target=b'<a href=https://elsewhere.invalid/?x=y></a>' if href else b'<a href="https://elsewhere.invalid/?x=y"></a>'
    return b'<!doctype html><link rel=stylesheet href=/styles.css>'+fillers+target

def local(binary,doc,args,sheet=CSS):
    got=[]
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            got.append(self.path)
            if self.path==replay.DOC:kind,body="html",doc
            elif self.path==PATH:kind,body="css",sheet
            else:self.send_error(404);return
            self.send_response(200);self.send_header("Content-Type",MIME[kind])
            self.send_header("Content-Length",str(len(body)));self.send_header("Connection","close");self.end_headers();self.wfile.write(body)
        def log_message(self,*_):pass
    server=ThreadingHTTPServer(("127.0.0.1",0),Handler)
    t=threading.Thread(target=server.serve_forever,kwargs={"poll_interval":.01},daemon=True);t.start()
    try:
        result=subprocess.run([str(binary),str(server.server_port),"--document-path",replay.DOC,
                        "--certify-static","--standards-body-flow","--viewport",*map(str,replay.OPTIONS),*args],
                              capture_output=True,timeout=14)
    finally:
        server.shutdown();server.server_close();t.join()
    return result,got

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for flag in ("renderer","baseline","chromium","out"):p.add_argument("--"+flag,type=Path,required=True)
    a=p.parse_args()
    assert replay.sha(a.chromium.read_bytes())==replay.PIN
    opt=("--fixed-first-frame","--capture-origin",replay.ORIGIN,"--capture-sheet",PATH)
    controls={}
    with sync_playwright() as w:
        b=w.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
        for name, n, unquoted in (("equals",0,True),("larger-budget",257,False),("both",257,True),("at-4096",511,True)):
            doc=document(n,unquoted)
            result,requests=local(a.renderer,doc,opt)
            assert result.returncode==0 and requests==[replay.DOC,PATH],(name,result.stderr,requests)
            ref,_=replay.reference(b,{replay.DOC:(MIME["html"],doc),PATH:(MIME["css"],CSS)})
            zig=replay.render(result)
            assert ref==zig and zig[1]==(0,128,0),(name,ref,zig)
            controls[name]={"rgb_sha256":zig[0],"routes":requests}
        b.close()
    failures={}
    for name,doc,binary,flags,reason in (
        ("legacy-syntax",document(0,True),a.baseline,opt,"UnsupportedAttributeSyntax"),
        ("legacy-cap",document(257,False),a.baseline,opt,"AttributeLimit"),
        ("opt-out-cap",document(257,False),a.renderer,(),"AttributeLimit"),
        ("bounded-cap",document(512,False),a.renderer,opt,"AttributeLimit"),
    ):
        result,requested=local(binary,doc,flags)
        assert result.returncode==1 and not result.stdout and reason.encode() in result.stderr,(name,result.returncode,result.stderr)
        assert all(r in (replay.DOC,PATH) for r in requested)
        failures[name]={"refusal":reason,"routes":requested}
    union=b"blockquote,body,dd,dl,dt,figcaption,figure,h1,h2,h3,h4,h5,h6,hr,html,li,ol,p,pre,table,ul"
    sheet=b"html,body{margin:0}"+union+b"{margin:0;padding:0} p{width:60px;height:30px;background:green}"
    shape=b"<!doctype html><link rel=stylesheet href=/styles.css><p></p>"
    r,routes=local(a.renderer,shape,opt,sheet)
    assert r.returncode==0 and routes==[replay.DOC,PATH],r.stderr
    with sync_playwright() as w:
        browser=w.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
        ref,_=replay.reference(browser,{replay.DOC:(MIME["html"],shape),PATH:(MIME["css"],sheet)})
        out=replay.render(r)
        assert out==ref and out[1]==(0,128,0)
        controls["wide-type-union"]={"rgb_sha256":out[0],"routes":routes}
        browser.close()
    for name,binary,mode,content in [
        ("old-wide-union",a.baseline,opt,sheet),
        ("ordinary-wide-union",a.renderer,(),sheet),
        ("non-type-union",a.renderer,opt,sheet.replace(b"blockquote",b"blockquote.example",1))]:
        q,got=local(binary,shape,mode,content)
        assert q.returncode==1 and not q.stdout and b"SelectorLimit" in q.stderr,(name,q.stderr)
        failures[name]={"refusal":"SelectorLimit","routes":got}
    a.out.write_text(json.dumps({"renderer_sha256":replay.sha(a.renderer.read_bytes()),"chromium_sha256":replay.PIN,
                                "exact_cases":controls,"atomic_controls":failures},indent=2,sort_keys=True)+"\n")
    print(len(controls),"RGB exact and",len(failures),"atomic refusal controls")
if __name__=="__main__":main()
