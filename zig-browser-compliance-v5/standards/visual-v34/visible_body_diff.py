"""Pinned Chromium versus the opt-in native body-box profile on owned, original-input loopback fixtures."""
import argparse
import base64
from hashlib import sha256, sha384
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import subprocess
from threading import Thread
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET

from PIL import Image
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
BOX = ("x", "y", "width", "height")
BASE = ("body{background-color:#fff}"
        ".marker{display:block;width:35px;height:20px;background-color:#bd3210}"
        ".second{display:block;width:24px;height:12px;background-color:#278050}")
MARKER = '<div class="marker"></div>'
SECOND = '<div class="second"></div>'

# Distinct layout behaviors, not permutations counted as independent features.
CASES = [
    ("ua-body-margin", "", MARKER, "pixel", 200, 140),
    ("author-reset-body-margin", "body{margin:0}", MARKER, "pixel", 200, 140),
    ("asymmetric-body-margins", "body{margin:4px 20px 7px 14px}", MARKER, "pixel", 200, 140),
    ("body-padding-content-origin", "body{padding:3px 9px 5px 13px}", MARKER, "pixel", 200, 140),
    ("body-explicit-content-width", "body{width:115px}", MARKER, "pixel", 200, 140),
    ("body-explicit-height", "body{height:90px}", MARKER, "pixel", 200, 140),
    ("body-auto-height-from-siblings", "", MARKER + SECOND, "pixel", 200, 140),
    ("body-background-propagates-to-canvas", "body{background-color:#efd7b0;margin:19px}", MARKER, "pixel", 200, 140),
    ("scroll-policy-composes-with-body-flow", ":root{scroll-behavior:smooth}body{margin:0;padding:5px}", MARKER, "first", 200, 140),
    ("body-width-reflows-at-small-viewport", "", MARKER, "pixel", 80, 110),
    ("action-geometry-from-body-content-origin",
     "body{margin:6px 9px;padding:3px}button{display:block;width:98px;height:34px;padding:0;border-width:0;background-color:#bd3210}",
     '<button id="action">OK</button>', "action", 200, 140),
    ("border-box-body-padding", "body{box-sizing:border-box;width:125px;height:85px;padding:5px}", MARKER, "pixel", 200, 140),
    ("unimplemented-parent-child-margin-collapse", ".marker{margin-top:5px}", MARKER, "refuse", 200, 140),
    ("split-root-and-body-backdrop", "html{background-color:#aabbcc}", MARKER, "pixel", 200, 140),
    ("split-backdrop-padding-box", "html{background:#1c293f}body{background:#ffe8b7;padding:5px;width:105px;height:62px}", MARKER, "pixel", 200, 140),
    ("initial-transparent-root-propagates-body", "body{background:#1c293f;padding:4px}", MARKER, "pixel", 200, 140),
    ("explicit-transparent-declaration-not-approximated", "html{background:transparent}body{background:#1c293f}", MARKER, "refuse", 200, 140),
    ("hidden-body-suppresses-background", "html{background:#303144}body{display:none;background:#ff0000}", MARKER, "hidden", 200, 140),
    ("hidden-root-suppresses-canvas", "html{display:none;background:#f11;color-scheme:dark}body{background:#ff0000}", MARKER, "hidden", 200, 140),
    ("authored-family-quiet-without-ink", 'body{font-family:system-ui,"Noto Sans";margin:4px}', MARKER, "pixel", 200, 140),
    ("authored-font-not-painted-with-fake-metrics", 'body{font-family:system-ui,"Noto Sans"}',
      '<p>Missing native metric binding</p>', "refuse", 200, 140),
    ("authored-line-height-not-approximated",
     "body{line-height:2}button{display:block;width:100px;height:40px;padding:0;border-width:0}",
     '<button id="action">OK</button>', "refuse", 200, 140),
]

OBSERVE = """() => {
 const rect = el => {
   const r=el.getBoundingClientRect(); return [r.x,r.y,r.width,r.height];
 };
 const body=rect(document.body);
 const a=document.querySelector('#action');
 const action=a ? rect(a) : null;
 const hit=a ? document.elementFromPoint(action[0]+action[2]/2,action[1]+action[3]/2)===a : null;
 return {body, action, hit, origin:[scrollX,scrollY]};
}"""

def sha(raw):
    return sha256(raw).hexdigest()

def chunks(css, markup):
    style=(BASE+css).encode()
    integrity=base64.b64encode(sha384(style).digest()).decode()
    doc=(f'<!doctype html><html><head><meta charset=utf-8><link rel=stylesheet href=case.css '
         f'integrity="sha384-{integrity}"></head><body>{markup}</body></html>').encode()
    return {"/fixture": (doc,"text/html"), "/case.css": (style,"text/css")}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for opt in ("chromium", "native", "rasterizer", "output"):
        p.add_argument("--"+opt,type=Path,required=True)
    p.add_argument("--strict",action="store_true")
    a=p.parse_args()
    assert sha(a.chromium.read_bytes())==PIN
    cases=[]
    with sync_playwright() as pw, TemporaryDirectory(prefix="body-flow-") as tmp:
        reference=pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True)
        for name,css,markup,scope,width,height in CASES:
            served=chunks(css,markup)
            paths=[]
            class Handler(BaseHTTPRequestHandler):
                def log_message(self,*_):
                    pass
                def do_GET(self):
                    paths.append(self.path)
                    if self.path not in served:
                        self.send_error(404)
                        return
                    data,ctype=served[self.path]
                    self.send_response(200)
                    self.send_header("Content-Type",ctype)
                    self.send_header("Content-Length",str(len(data)))
                    self.end_headers()
                    self.wfile.write(data)
            with ThreadingHTTPServer(("127.0.0.1",0), Handler) as srv:
                t=Thread(target=srv.serve_forever,daemon=True)
                t.start()
                try:
                    args=[str(a.native.resolve()),str(srv.server_port),"--certify-static","--standards-body-flow",
                          "--viewport",str(width),str(height)]
                    if scope=="first":
                        args.append("--fixed-first-frame")
                    native=subprocess.run(args,capture_output=True,timeout=8)
                finally:
                    srv.shutdown()
                    t.join()
            # Chromium sees the same content and SRI, with all other requests denied.
            with reference.new_context(offline=True,java_script_enabled=False,service_workers="block",
                 color_scheme="light",reduced_motion="no-preference",device_scale_factor=1,
                 viewport={"width":width,"height":height}) as ctx:
                visited=[]
                def intercept(r):
                    u=r.request.url
                    key=u.removeprefix("https://owned.test")
                    if key in served and u=="https://owned.test"+key:
                        visited.append(key)
                        raw,ctype=served[key]
                        r.fulfill(status=200,body=raw,content_type=ctype)
                    else:
                        r.abort()
                ctx.route("**/*",intercept)
                pg=ctx.new_page()
                assert pg.goto("https://owned.test/fixture",timeout=5000).ok
                chrome=pg.evaluate(OBSERVE)
                pix=Image.open(BytesIO(pg.screenshot(timeout=5000))).convert("RGB")
                chrome["rgb_sha256"]=sha(pix.tobytes())
            assert visited==["/fixture","/case.css"], visited
            zig={"requests":paths,"exit":native.returncode,"stdout_bytes":len(native.stdout),
                 "stderr":native.stderr.decode(errors="replace")}
            if scope=="refuse":
                disposition="atomic_refusal" if native.returncode==1 and not native.stdout and paths==visited else "incorrect_acceptance_or_error"
            elif not native.returncode:
                frame=json.loads(native.stdout)
                receipt=frame["certificate"]
                svg=frame["svg"]
                ET.fromstring(svg)
                zig["body"]=[frame["body_geometry"][k] for k in BOX] if "body_geometry" in frame else [0,0,0,0]
                zig["actions"]=frame["actions"]
                zig["scope"]=receipt["scope"]
                zig["fixed_scroll_declarations"]=receipt.get("fixed_scroll_declarations",0)
                inp=Path(tmp)/"frame.svg"
                out=Path(tmp)/"frame.png"
                inp.write_text(svg)
                subprocess.run([str(a.rasterizer.resolve()),str(inp),"--export-filename",str(out)],
                               check=True,capture_output=True,timeout=8)
                with Image.open(out) as image:
                    zig["rgb_sha256"]=sha(image.convert("RGB").tobytes())
                equal=chrome["origin"]==[0,0] and zig["body"]==chrome["body"] and paths==visited
                if scope=="first":
                    equal &= zig["fixed_scroll_declarations"]==1
                if scope=="action":
                    equal &= (chrome["hit"] and len(zig["actions"])==1 and
                              [zig["actions"][0]["rect"][k] for k in BOX]==chrome["action"])
                    disposition="geometry_exact" if equal else "mismatch"
                else:
                    equal &= not zig["actions"] and chrome["rgb_sha256"]==zig["rgb_sha256"]
                    disposition="pixels_and_geometry_exact" if equal else "mismatch"
            else:
                disposition="unsupported" if not native.stdout else "partial_frame_error"
            cases.append({"name":name,"scope":scope,"disposition":disposition,"native":zig,"chromium":chrome})
            print(f"{name}: {disposition}",flush=True)
        reference.close()
    a.output.write_text(json.dumps({"chromium_sha256":PIN,"native_sha256":sha(a.native.read_bytes()),
                                   "cases":cases},indent=2)+"\n")
    if a.strict:
        assert all(row["disposition"] in {"geometry_exact","pixels_and_geometry_exact","atomic_refusal"}
                   for row in cases)

if __name__=="__main__":
    main()
