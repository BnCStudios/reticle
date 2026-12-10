#!/usr/bin/env python3
"""Authored HTML recovery + real linked CSS integration and refusal controls."""
import argparse
import base64
import hashlib
import json
import subprocess
import tempfile
import threading
from pathlib import Path
from http.server import ThreadingHTTPServer
from playwright.sync_api import sync_playwright
import replay

ORIGIN = replay.ORIGIN
DOC = "/css/demo/page.html"
LINK = "/css/theme.css"
CSS = b":root{--color:green} p{width:96px;height:40px;margin:0;background:var(--color)}"
INTEGRITY = base64.b64encode(hashlib.sha256(CSS).digest()).decode()


def page(src=".././theme.css", attrs="", after="<p><p>"):
    return ("<!-- Comments, implicit body and optional paragraph ends must recover -->"
            "<!doctype html><style>body{margin:0}</style>"
            f'<link rel="stylesheet" href="{src}" {attrs}>'
            + after).encode()


def render(binary, source, sheet=CSS, route=LINK, flags=(), mime=replay.SHEET_TYPE):
    authority=ThreadingHTTPServer(("127.0.0.1",0),replay.probe_server())
    authority.resources={DOC:(replay.HTML_TYPE,source),route:(mime,sheet)}
    authority.requests=[]
    t=threading.Thread(target=authority.serve_forever,kwargs={"poll_interval":.01})
    t.start()
    try:
        command=[str(binary),str(authority.server_port),"--http-html-bytes","--recover-static-html","--certify-static",
                 "--standards-body-flow","--viewport",*map(str,replay.VIEW),"--document-path",DOC,
                 "--capture-origin",ORIGIN,"--capture-sheet",route,*flags]
        p=subprocess.run(command,capture_output=True,timeout=10)
    finally:
        authority.shutdown();authority.server_close();t.join()
    return p, authority.requests


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("renderer","baseline","chromium","out"):
        p.add_argument("--"+name,required=True,type=Path)
    a=p.parse_args()
    assert replay.digest(a.chromium.read_bytes())==replay.CHROMIUM
    successes=[]
    failures=[]
    fixtures={"relative":page(),"root":page("/css/other/../theme.css"),
              "same-origin":page(ORIGIN+"/css/other/../theme.css"),
              "integrity":page(attrs='integrity="sha256-'+INTEGRITY+'"')}
    with tempfile.TemporaryDirectory() as root, sync_playwright() as pw:
        root=Path(root)
        (root/DOC[1:]).parent.mkdir(parents=True)
        (root/LINK[1:]).write_bytes(CSS)
        b=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
            args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
        for name,raw in fixtures.items():
            (root/DOC[1:]).write_bytes(raw)
            side={"path":DOC[1:],"resources":{DOC[1:]:replay.blob_sha(raw),LINK[1:]:replay.blob_sha(CSS)}}
            baseline,_=render(a.baseline,raw)
            proc,requests=render(a.renderer,raw)
            assert baseline.returncode in (1,2) and not baseline.stdout
            assert proc.returncode==0 and requests==[DOC,LINK],(name,proc.stderr,requests)
            frame=json.loads(proc.stdout)
            svg=root/"frame.svg"; svg.write_text(frame["svg"])
            png=root/"frame.png"
            subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page",
                f"--export-width={replay.VIEW[0]}",f"--export-height={replay.VIEW[1]}",
                f"--export-filename={png}"],capture_output=True,check=True,timeout=12)
            n=replay.image_digest(png.read_bytes())
            c=replay.chromium(b,root,side)
            assert n==c and n["nonuniform"],(name,n,c)
            successes.append({"name":name,"rgb_sha256":n["rgb"],"native_routes":requests})
        b.close()
    controls=[
        ("undeclared-link",page("other.css"),{}, "UnlistedCaptureStylesheet",[DOC]),
        ("inactive-script-disabled",page(after="<script></script><p>"),{},"UnsupportedRecoveredDocumentScope",[DOC]),
        ("iri-is-not-authority",page("https://outside.invalid/theme.css"),{},"StylesheetOriginMismatch",[DOC]),
        ("style-mime",page(),{"mime":"text/plain"},"NotStylesheet",[DOC, LINK]),
        ("integrity",page(attrs='integrity="sha256-'+INTEGRITY+'"'),{"sheet":b"p{background:red}"},"StylesheetIntegrityMismatch",[DOC,LINK]),
    ]
    for name,raw,kwargs,reason,paths in controls:
        r,seen=render(a.renderer,raw,**kwargs)
        assert r.returncode==1 and not r.stdout and reason.encode() in r.stderr and seen==paths,(name,r.stderr,seen)
        failures.append({"name":name,"error":reason,"requested":seen})
    a.out.write_text(json.dumps({"renderer_sha256":replay.digest(a.renderer.read_bytes()),
        "baseline_sha256":replay.digest(a.baseline.read_bytes()),"chromium_sha256":replay.CHROMIUM,
        "exact_authored":successes,"atomic_controls":failures},indent=2,sort_keys=True)+"\n")
    print(len(successes),"exact,",len(failures),"refused")


if __name__=="__main__":
    main()
