"""Verify the exact archived Dashboard's raw HTTP byte entry and SRI."""
import argparse
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import threading
from xml.etree import ElementTree as ET

from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright
from legacy_html_product import FONT, PIN, sha

ORIGIN = "https://getbootstrap.com"
DOC = "/docs/5.3/examples/dashboard/"
MAIN = "/docs/5.3/dist/css/bootstrap.min.css"
LOCAL = DOC + "dashboard.css"
LOCK = {
    DOC: "d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c",
    MAIN: "9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d",
    LOCAL: "36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d",
}
BOLD = "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5"
VIEW = {"width":1280,"height":800}
SVG = "{http://www.w3.org/2000/svg}"
CHROME_PNG = "50d2db99beeb0d499a17b2b87abb1550a6ce668c46e0e6a104c2c18e11bf6cf6"


def native_run(exe, port, args, visits, byte_aware):
    visits.clear()
    cmd = [str(exe.resolve()),str(port),"--document-path",DOC,
           "--capture-origin",ORIGIN,"--capture-sheet",MAIN,"--capture-sheet",LOCAL,
           "--certify-static","--fixed-first-frame","--standards-body-flow","--viewport","1280","800",
           "--font-regular",str(args.font.resolve()),"--font-bold",str(args.bold.resolve())]
    if byte_aware:cmd.append("--http-html-bytes")
    run = subprocess.run(cmd,capture_output=True,timeout=20,check=True)
    assert visits == [DOC,MAIN,LOCAL], visits
    frame = json.loads(run.stdout)
    assert frame["viewport"] == VIEW and frame["certificate"]["rules_admitted"]>0
    if byte_aware:
        assert b"HTML byte input: utf-8 via meta_prescan; 21872 response bytes, 21872 UTF-8 bytes" in run.stderr
    return frame


def png(svg, path, inkscape):
    assert len(svg) < 1024*1024 and "<!" not in svg and "<?" not in svg
    doc=ET.fromstring(svg)
    assert doc.tag==SVG+"svg"
    for n in doc.iter():
        assert n.tag.startswith(SVG) and n.tag.split("}",1)[1] not in ("script","foreignObject","image")
        for k,v in n.attrib.items():
            if k in ("href","{http://www.w3.org/1999/xlink}href"): assert v.startswith("#")
            assert not k.lower().startswith("on") and not re.search(r"url\(['\"]?[^#]",v,re.I)
    svg_file=path.with_suffix(".svg")
    svg_file.write_text(svg,encoding="utf-8")
    subprocess.run([str(inkscape.resolve()),str(svg_file.resolve()),"--batch-process","--export-area-page",
                    "--export-type=png","--export-width=1280","--export-height=800",
                    f"--export-filename={path.resolve()}"],capture_output=True,check=True,timeout=20)
    svg_file.unlink()
    return path.read_bytes()


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("native","chromium","font","bold","inkscape","html","main-css","dashboard-css","out"):
        p.add_argument("--"+key,required=True,type=Path)
    a=p.parse_args()
    assert sha(a.chromium.read_bytes())==PIN and sha(a.font.read_bytes())==FONT and sha(a.bold.read_bytes())==BOLD
    assets={DOC:a.html.read_bytes(),MAIN:a.main_css.read_bytes(),LOCAL:a.dashboard_css.read_bytes()}
    assert {p:sha(v) for p,v in assets.items()}==LOCK
    digest=base64.b64encode(hashlib.sha384(assets[MAIN]).digest())
    expected=b'sha384-'+digest
    assert expected in assets[DOC] and assets[MAIN].startswith(b'@charset "UTF-8";')
    assert expected in next(x for x in re.findall(br"<link\b[^>]*>",assets[DOC]) if b"bootstrap.min.css" in x)
    visits=[]
    class Listener(BaseHTTPRequestHandler):
        def do_GET(self):
            visits.append(self.path)
            if self.path not in assets:
                self.send_error(404);return
            body=assets[self.path]
            self.send_response(200);self.send_header("Content-Length",str(len(body)))
            self.send_header("Content-Type","text/html" if self.path==DOC else "text/css")
            self.end_headers();self.wfile.write(body)
        def log_message(self,*_):pass
    server=ThreadingHTTPServer(("127.0.0.1",0),Listener)
    thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start()
    try:
        control=native_run(a.native,server.server_port,a,visits,False)
        encoded=native_run(a.native,server.server_port,a,visits,True)
        assert encoded==control
    finally:
        server.shutdown();server.server_close();thread.join()

    with sync_playwright() as pw:
        b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,
                             args=["--disable-background-networking"])
        ctx=b.new_context(offline=True,java_script_enabled=False,service_workers="block",viewport=VIEW,device_scale_factor=1,
                          locale="en-US",timezone_id="UTC",color_scheme="light")
        requested=[]
        def route(r):
            path=r.request.url.removeprefix(ORIGIN)
            if r.request.method!="GET" or path not in assets:
                r.abort();return
            requested.append(path)
            r.fulfill(body=assets[path],headers={"Content-Type":"text/html" if path==DOC else "text/css",
                       "Content-Security-Policy":"default-src 'none'; style-src 'self' 'unsafe-inline'; img-src data:; script-src 'none'"})
        ctx.route("**/*",route)
        page=ctx.new_page();page.goto(ORIGIN+DOC,wait_until="load")
        assert sorted(requested)==sorted(assets)
        ref=page.screenshot(); assert sha(ref)==CHROME_PNG
        shape=page.evaluate("()=>({encoding:document.characterSet,title:document.title,tableCells:document.querySelectorAll('th,td').length})")
        assert shape["encoding"]=="UTF-8" and shape["tableCells"]==85
        b.close()
    a.out.parent.mkdir(parents=True,exist_ok=True)
    native=png(encoded["svg"],a.out.with_suffix(".native.png"),a.inkscape)
    (a.out.with_suffix(".chromium.png")).write_bytes(ref)
    native_rgb=Image.open(BytesIO(native)).convert("RGB")
    chrome_rgb=Image.open(BytesIO(ref)).convert("RGB")
    assert native_rgb.size==chrome_rgb.size==(1280,800) and any(lo!=hi for lo,hi in native_rgb.getextrema())
    delta=ImageChops.difference(native_rgb,chrome_rgb)
    pixels=delta.tobytes()
    diffs=sum(bool(pixels[i]|pixels[i+1]|pixels[i+2]) for i in range(0,len(pixels),3))
    report={"original_url":ORIGIN+DOC,"asset_sha256":LOCK,"native_sha256":sha(a.native.read_bytes()),
            "charset":shape["encoding"],"chromium_title":shape["title"],"chromium_cells":shape["tableCells"],
            "legacy_and_byte_profile_entire_frame_identical":True,"native_svg_sha256":sha(encoded["svg"].encode()),
            "native_png_sha256":sha(native),"chromium_png_sha256":sha(ref),"differing_rgb_pixels":diffs,
            "pixel_denominator":1280*800,"new_wpt_or_site_credit":0}
    a.out.write_text(json.dumps(report,indent=2)+"\n");print(report)


if __name__=="__main__":
    main()
