"""Compare one safe, same-origin CSS resource capability with the pinned Chromium."""
import argparse
from collections import Counter
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
from threading import Thread
import xml.etree.ElementTree as ET

from playwright.sync_api import sync_playwright

import sys
sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
from chromium_gate import chromium_identity
from wide_css import write_json

SVG="{http://www.w3.org/2000/svg}"
BASE=b'<style>body{margin:16px}button{display:block;box-sizing:border-box;width:96px;height:40px;background:#112244;color:#ffffff;border-width:0px}</style>'
BUTTON=b'<button id=proof>Join</button>'
CSS_A=b"button{width:132px;background:#285a79;color:#eeeeee}"
CSS_B=b"button{width:158px;background:#9c3831;color:#ffffff}"
CASES = [
 ("relative", b'<link rel=stylesheet href="a.css">', 500, ["/a.css"]),
 ("root-relative", b'<link rel=STYLESHEET href="/a.css">', 500, ["/a.css"]),
 ("two-sheets", b'<link rel=stylesheet href="/a.css"><link rel=stylesheet href="/b.css">',500,["/a.css","/b.css"]),
 ("later-inline", b'<link rel=stylesheet href="/a.css"><style>button{background:#229966}</style>',500,["/a.css"]),
 ("external-important", b'<link rel=stylesheet href="/important.css"><style>button{color:#abcdee}</style>',500,["/important.css"]),
 ("narrow-media", b'<link rel=stylesheet href="/a.css"><link rel=stylesheet href="/b.css" media="(min-width:400px)">',350,["/a.css"]),
 ("wide-media", b'<link rel=stylesheet href="/a.css"><link rel=stylesheet href="/b.css" media="(min-width:400px)">',500,["/a.css","/b.css"]),
 ("disabled", b'<link rel=stylesheet href="/a.css"><link rel=stylesheet href="/b.css" disabled>',500,["/a.css"]),
]
RESPONSES={"/a.css":CSS_A,"/b.css":CSS_B,"/important.css":b"button{width:132px;background:#285a79;color:#fedcba!important}"}

def unpack(frame):
    action,=frame["actions"]
    tree=ET.fromstring(frame["svg"])
    filled=[]
    for rect in tree.findall(SVG+"rect"):
        if all(k in rect.attrib for k in ("x","y","width","height")):
            metrics={k:float(rect.get(k)) for k in ("x","y","width","height")}
            if metrics==action["rect"]:
                filled.append(rect.get("fill"))
    color_fills={el.get("fill") for el in tree.iter() if el.get("data-kind")=="glyph"}
    if len(filled)!=1 or len(color_fills)!=1:
        raise ValueError("Action paint or glyphs not independently identifiable.")
    return {"name":action["name"],"rect":action["rect"],"background":filled[0],"color":color_fills.pop()}

def comparison(browser, old, zig, width, document):
    calls=[]
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_):
            pass
        def do_GET(self):
            calls.append(self.path)
            value=document if self.path=="/fixture" else RESPONSES.get(self.path)
            if value is None:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type","text/html" if self.path=="/fixture" else "text/css")
            self.send_header("Content-Length",str(len(value)))
            self.end_headers()
            self.wfile.write(value)
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        t=Thread(target=server.serve_forever,kwargs={"poll_interval":0.02},daemon=True)
        t.start()
        try:
            view=browser.new_page(viewport={"width":width,"height":240})
            load=view.goto(f"http://127.0.0.1:{server.server_port}/fixture",wait_until="load",timeout=10000)
            if not load.ok:
                raise ValueError("Pinned Chromium did not load the exact fixture.")
            expected=view.evaluate("""() => {
                function hex(s){return '#'+Array.from(s.matchAll(/[0-9]+/g),
                  m=>Number(m[0]).toString(16).padStart(2,'0')).slice(0,3).join('')}
                const b=document.getElementById('proof'),r=b.getBoundingClientRect(),s=getComputedStyle(b)
                return {name:b.textContent,rect:{x:r.x,y:r.y,width:r.width,height:r.height},
                        background:hex(s.backgroundColor),color:hex(s.color)}
            }""")
            view.close()
            prior=subprocess.run([str(old),str(server.server_port),"--viewport",str(width),"240"],capture_output=True,timeout=5)
            before=list(calls)
            got=subprocess.run([str(zig),str(server.server_port),"--viewport",str(width),"240"],capture_output=True,timeout=5)
            observed=unpack(json.loads(got.stdout)) if got.returncode==0 else {"error":got.stderr.decode().strip()}
            request_trace=calls[len(before):]
        finally:
            server.shutdown()
            t.join(timeout=2)
    return expected, observed, request_trace, {"exit":prior.returncode,"error":prior.stderr.decode().strip(),"has_frame":bool(prior.stdout)}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("chromium","old-zig","zig","output"):
        p.add_argument("--"+name,type=Path,required=True)
    a=p.parse_args()
    c,version,digest=chromium_identity(a.chromium,"158.0.8127.107")
    old,zig=a.old_zig.resolve(strict=True),a.zig.resolve(strict=True)
    rows=[]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(c),chromium_sandbox=True,headless=True,
                                    args=["--disable-background-networking","--disable-sync"])
        for name,links,width,paths in CASES:
            source=b"<!doctype html>"+BASE+links+BUTTON
            ref,got,requested,prior=comparison(browser,old,zig,width,source)
            matched=(ref==got and requested==["/fixture",*paths] and
                     prior=={"exit":1,"error":"zig-styled-browser: UnsupportedExternalStylesheet","has_frame":False})
            rows.append({"case":name,"document_sha256":hashlib.sha256(source).hexdigest(),"viewport":[width,240],
                         "expected_paths":paths,"chromium":ref,"zig":got,"zig_requests":requested,
                         "old_zig":prior,"match":matched})
        browser.close()
    report={"scope":"Authored trustworthy same-origin localhost stylesheets, not upstream WPT or live-site CSS.",
            "browser":{"version":version,"sha256":digest},"native_sha256":hashlib.sha256(zig.read_bytes()).hexdigest(),
            "previous_sha256":hashlib.sha256(old.read_bytes()).hexdigest(),"cases":rows,"passed":sum(r["match"] for r in rows)}
    write_json(a.output,report)
    print(json.dumps(rows,ensure_ascii=False),flush=True)
    return int(report["passed"]!=len(rows))


if __name__=="__main__":
    raise SystemExit(main())
