#!/usr/bin/env python3
"""Pinned Chromium differential for the native same-origin CSS import graph."""
import argparse
import hashlib
import io
import json
import subprocess
import tempfile
import threading
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from PIL import Image
from playwright.sync_api import sync_playwright

ORIGIN="https://wpt.invalid"
PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
DOC="/css/screens/main.html"
OPTIONS=(360,200)
CSP="default-src 'none'; style-src 'self' 'unsafe-inline'; base-uri 'none'; form-action 'none'"

def sha(b): return hashlib.sha256(b).hexdigest()
def html(css="", href=None):
    link=f'<link rel="stylesheet" href="{href}">' if href else ""
    return f'<!doctype html>{link}<style>{css} body{{margin:0}}main{{width:80px;height:50px}}</style><main></main>'.encode()

def environment(doc, sheets):
    return {DOC:("text/html; charset=utf-8",doc),
        **{p:("text/css; charset=utf-8",c.encode()) for p,c in sheets.items()}}

def display(data):
    with Image.open(io.BytesIO(data)) as png:
        pixels=png.convert("RGB")
        assert pixels.size==OPTIONS
        return sha(pixels.tobytes()),pixels.getpixel((20,20)),pixels.getpixel((90,55))

def native(binary, resources, licensed=None, flags=True, extra=()):
    reached=[]
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            reached.append(self.path)
            if self.path not in resources:
                self.send_error(404);return
            kind, raw=resources[self.path]
            self.send_response(200);self.send_header("Content-Type",kind)
            self.send_header("Content-Length",str(len(raw)));self.send_header("Connection","close")
            self.end_headers();self.wfile.write(raw)
        def log_message(self,*_):pass
    server=ThreadingHTTPServer(("127.0.0.1",0),Handler)
    t=threading.Thread(target=server.serve_forever,kwargs={"poll_interval":.01},daemon=True);t.start()
    try:
        args=[str(binary),str(server.server_port),"--certify-static","--standards-body-flow","--http-html-bytes",
            "--recover-static-html","--document-path",DOC,"--capture-origin",ORIGIN,"--viewport",*map(str,OPTIONS)]
        if flags:args.append("--capture-css-imports")
        args.extend(extra)
        for route in (licensed if licensed is not None else [u for u in resources if u!=DOC]):
            args.extend(("--capture-sheet",route))
        p=subprocess.run(args,capture_output=True,timeout=12)
    finally:server.shutdown();server.server_close();t.join()
    return p,reached

def render(p):
    with tempfile.TemporaryDirectory(prefix="import-capture-proof-") as d:
        s=Path(d)/"frame.svg"; n=Path(d)/"frame.png"
        s.write_text(json.loads(p.stdout)["svg"])
        subprocess.run(["inkscape",str(s),"--batch-process","--export-area-page",
            f"--export-width={OPTIONS[0]}",f"--export-height={OPTIONS[1]}",
            f"--export-filename={n}"],check=True,capture_output=True,timeout=12)
        return display(n.read_bytes())

def reference(browser,resources):
    ctx=browser.new_context(offline=True,java_script_enabled=False,service_workers="block",
                            viewport=dict(zip(("width","height"),OPTIONS)),device_scale_factor=1)
    got=[];other=[]
    def route(r):
        url=r.request.url
        local=url[len(ORIGIN):] if url.startswith(ORIGIN+"/") else None
        if r.request.method=="GET" and local in resources:
            mime, data=resources[local]
            got.append(local);r.fulfill(status=200,headers={"Content-Type":mime,"Content-Security-Policy":CSP},body=data)
        else:other.append(url);r.abort()
    try:
        ctx.route("**/*",route)
        page=ctx.new_page()
        response=page.goto(ORIGIN+DOC,wait_until="load",timeout=7000)
        assert response and response.ok and not other, other
        return display(page.screenshot(timeout=6000)),got
    finally:ctx.close()

def main():
    q=argparse.ArgumentParser(description=__doc__)
    for key in ("baseline","renderer","chromium","out"):q.add_argument("--"+key,type=Path,required=True)
    a=q.parse_args()
    assert sha(a.chromium.read_bytes())==PIN
    shared={"/css/screens/shell.css":"/* lead */ @import url(../common/base.css); main{background:var(--ink)}",
            "/css/common/base.css":"@charset \"utf-8\"; @import './layers/ink.css'; :root{--ink:var(--leaf)}",
            "/css/common/layers/ink.css":":root{--leaf:green}"}
    entries=[
       ("identity-and-nesting",html(href="shell.css"),shared,(0,128,0),list(shared)),
       ("descendant-order",html(href="shell.css"),{**shared,"/css/common/base.css":shared["/css/common/base.css"]+"main{color:blue;--ink:#123456}"},(18,52,86),list(shared)),
       ("document-order",html("main{background:#cc3388}",href="/css/screens/shell.css"),shared,(204,51,136),list(shared)),
       ("inline-relative",html('@import "./local.css";'),{"/css/screens/local.css":"main{background:orange}"},(255,165,0),["/css/screens/local.css"]),
       ("inline-string-and-url-order",html('@import "./local.css";@import url(last.css);'),{
          "/css/screens/local.css":"main{background:orange}","/css/screens/last.css":"main{background:green}"},(0,128,0),["/css/screens/local.css","/css/screens/last.css"]),
       ("matching-media",html('@import "./local.css" screen and (min-width:200px);'),{
          "/css/screens/local.css":"main{background:green}"},(0,128,0),["/css/screens/local.css"]),
       ("nonmatching-is-not-cascade",html('@import "./local.css" (min-width:999px);'),{
          "/css/screens/local.css":"main{background:green}"},(255,255,255),[]),
       ("import-supports-true",html('@import "./local.css" supports(display: block);'),{
          "/css/screens/local.css":"main{background:green}"},(0,128,0),["/css/screens/local.css"]),
       ("import-supports-false-grammar",html('@import "./local.css" supports(display: nonsense);'),{
          "/css/screens/local.css":"main{background:green}"},(255,255,255),[]),
       ("commented-media-with-absolute-units",html('@import "./local.css" (min-width: 1px) and /* screen */ (max-width: 40000in), nonsense;'),{
          "/css/screens/local.css":"main{background:green}"},(0,128,0),["/css/screens/local.css"]),
       ("duplicate-occurrence-source-order",html('@import "a.css";@import "b.css";@import "a.css";'),{
          "/css/screens/a.css":"main{background:green}","/css/screens/b.css":"main{background:red}"},(0,128,0),["/css/screens/a.css","/css/screens/b.css","/css/screens/a.css"]),
    ]
    passes=[]
    negatives=[]
    with sync_playwright() as w:
        b=w.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
                            args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
        for name,doc,sheets,expected,loads in entries:
            files=environment(doc,sheets)
            old,_=native(a.baseline,files)
            assert old.returncode!=0 and not old.stdout
            p,requested=native(a.renderer,files)
            assert p.returncode==0 and requested==[DOC,*loads],(name,p.stderr,requested)
            observed=render(p)
            stock,get=reference(b,files)
            assert observed==stock and observed[1]==expected,(name,observed,stock)
            passes.append({"name":name,"rgb_sha256":observed[0],"native_requests":requested,"chromium_requests":get})
        b.close()
    controls=[
       ("without-opt-in",environment(html('@import "local.css";'),{"/css/screens/local.css":"main{background:green}"}),[DOC],"UnsupportedAtRule",None,False),
       ("unlisted-path",environment(html('@import "local.css";'),{"/css/screens/local.css":"main{background:green}"}),[DOC],"UnlistedCaptureStylesheet",["/css/screens/other.css"],True),
       ("external-origin-is-not-resource-authority",environment(html('@import "https://outside.invalid/local.css";'),{"/css/screens/local.css":"main{background:green}"}),[DOC],"StylesheetOriginMismatch",None,True),
       ("cycle",environment(html(href="a.css"),{"/css/screens/a.css":"@import 'b.css';","/css/screens/b.css":"@import 'a.css';"}),[DOC,"/css/screens/a.css","/css/screens/b.css","/css/screens/a.css"],"StylesheetImportCycle",None,True),
       ("unproved-layer-import",environment(html('@import "local.css" layer(theme);'),{"/css/screens/local.css":"main{background:green}"}),[DOC],"UnsupportedStylesheetImportQualifier",None,True),
       ("late-import",environment(html('main{color: red}@import "local.css";'),{"/css/screens/local.css":"main{background:green}"}),[DOC],"UnsupportedAtRule",None,True)]
    for name,files,loads,error,allow,enabled in controls:
        p,requested=native(a.renderer,files,allow,enabled)
        assert p.returncode==1 and not p.stdout and error.encode() in p.stderr and requested==loads,(name,p.returncode,p.stderr,requested)
        negatives.append({"name":name,"refusal":error,"requests":requested})
    a.out.write_text(json.dumps({"chromium_sha256":PIN,"native_sha256":sha(a.renderer.read_bytes()),"positive":passes,
                     "negative":negatives},sort_keys=True,indent=2)+"\n")
    print(len(passes),"Chromium-exact frames and",len(negatives),"atomic controls")
if __name__=="__main__":main()
