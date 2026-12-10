#!/usr/bin/env python3
"""Exact, offline Dashboard replay. No original page code ever runs."""
import argparse
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import importlib.util
from io import BytesIO
import json
from pathlib import Path
import re
from threading import Thread
import subprocess
import tempfile

from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

ORIGIN = "https://getbootstrap.com"
DOC = "/docs/5.3/examples/dashboard/"
ASSETS = {
    DOC: ("new-dashboard.html", "text/html", "d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"),
    "/docs/5.3/dist/css/bootstrap.min.css": ("bootstrap.min.css", "text/css", "9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"),
    DOC+"dashboard.css": ("dashboard.css", "text/css", "36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d"),
}
CHROMIUM_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
VIEW = (1280,800)
BASELINE_REFERENCE_SHA = "50d2db99beeb0d499a17b2b87abb1550a6ce668c46e0e6a104c2c18e11bf6cf6"

def sha(data):
    return hashlib.sha256(data).hexdigest()

def import_fixture(path):
    spec = importlib.util.spec_from_file_location('site_replay_fixture', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

@contextmanager
def loopback(pins):
    requests = []
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_GET(self):
            requests.append(self.path)
            if self.path not in pins:
                self.send_error(404)
                return
            body = pins[self.path]
            self.send_response(200)
            self.send_header("Content-Type", ASSETS[self.path][1])
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    t = Thread(target=server.serve_forever, daemon=True)
    t.start()
    try: yield server.server_port, requests
    finally:
        server.shutdown()
        server.server_close()
        t.join()

def native(zig, fixture, pins, ink, out, label):
    args = ["--certify-static","--fixed-first-frame","--standards-body-flow","--viewport",*map(str,VIEW),
            "--document-path",DOC,"--capture-origin",ORIGIN]
    for path in pins:
        if path != DOC: args.extend(("--capture-sheet",path))
    with loopback(pins) as (port, requests), tempfile.TemporaryDirectory(prefix="dash-pair-") as tmp:
        env = {"PATH": "/usr/bin:/bin", "HOME": tmp, "LC_ALL": "C.UTF-8"}
        # Use a stderr pipe: two Zig writers can overwrite one another when
        # redirected to a seekable regular file. Keep the viewport payload
        # spooled and read it only under the established snapshot bound.
        with tempfile.TemporaryFile() as output:
            process = subprocess.run([zig,str(port),*args],env=env,cwd=tmp,timeout=60,
                                     stdin=subprocess.DEVNULL,stdout=output,stderr=subprocess.PIPE)
            output.seek(0)
            stdout = output.read(fixture.MAX_SNAPSHOT+1)
        code, stderr = process.returncode, process.stderr
        if len(stderr) > 8192: raise ValueError("Native diagnostic too large")
        snap = {"binary_sha256":sha(zig.read_bytes()),"options":args,"requests":requests[:],"exit":code,
                "stdout_bytes":len(stdout),"stderr":stderr.decode("utf-8","replace")}
        # Known scoped replay requires all three assets, exactly once and in authored order.
        if tuple(requests) != tuple(pins):
            raise ValueError(f"Unexpected loopback request sequence: {requests!r}")
        if code:
            if stdout: raise ValueError("Failed native route emitted bytes")
            return dict(snap, status="rejected"), None
        if len(stdout)>fixture.MAX_SNAPSHOT:
            raise ValueError("Native frame too large")
        doc = json.loads(stdout)
        assert (doc["viewport"]["width"], doc["viewport"]["height"]) == VIEW
        n = fixture.verify_svg(doc["svg"], VIEW)
        s = Path(tmp)/"frame.svg"; s.write_text(doc["svg"],encoding="utf-8")
        p = Path(tmp)/"frame.png"
        subprocess.run([ink,str(s),"--batch-process","--export-area-page","--export-type=png",
                        f"--export-width={VIEW[0]}",f"--export-height={VIEW[1]}",f"--export-filename={p}"],
                       env=env,cwd=tmp,timeout=20,check=True,capture_output=True)
        data=p.read_bytes(); assert fixture.png_size(data)==VIEW
        out.joinpath(label+".png").write_bytes(data)
        return dict(snap,status="rendered",png_sha256=sha(data),svg_elements=n,action_count=len(doc.get("actions",[]))), data

def chromium(chrome,pins,observer=None):
    intercepted = []
    blocked = []
    csp = "default-src 'none'; style-src 'self' 'unsafe-inline'; img-src data:; script-src 'none'"
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=str(chrome),headless=True,chromium_sandbox=True,
                                    args=["--disable-background-networking"])
        ctx = browser.new_context(offline=True,java_script_enabled=False,service_workers="block",
                                  viewport=dict(zip(("width","height"),VIEW)), device_scale_factor=1,
                                  locale="en-US", timezone_id="UTC",color_scheme="light")
        def routing(r):
            url=r.request.url
            path=url[len(ORIGIN):] if url.startswith(ORIGIN+"/") else None
            if r.request.method=="GET" and path in pins:
                intercepted.append(path)
                r.fulfill(status=200,body=pins[path],headers={
                    "Content-Type":ASSETS[path][1],"Content-Security-Policy":csp})
            else:
                blocked.append(url)
                r.abort()
        ctx.route("**/*", routing)
        page = ctx.new_page()
        response=page.goto(ORIGIN+DOC,wait_until="load")
        assert response and response.ok and page.url==ORIGIN+DOC
        observations = observer(page) if observer else None
        actual=page.screenshot()
        browser.close()
    assert sorted(intercepted)==sorted(pins)
    return actual, {"requests":intercepted,"blocked_requests":blocked,"executable_sha256":CHROMIUM_SHA,
                    "png_sha256":sha(actual),"scripts_enabled":False,"network_mode":"offline",
                    **({"observations": observations} if observer else {})}

def main():
    p=argparse.ArgumentParser()
    for k in ("project","baseline","out"):
        p.add_argument("--"+k,type=Path,required=True)
    for k in ("candidate","chromium"):
        p.add_argument("--"+k,type=Path)
    p.add_argument("--inkscape",type=Path,default=Path("/usr/bin/inkscape"))
    a=p.parse_args()
    root=a.project.resolve(strict=True); out=a.out.resolve()
    out.mkdir(parents=True,exist_ok=False)
    harness=import_fixture(root/"site-comparison-v23/replay.py")
    pins={}
    for path,(name,_,digest) in ASSETS.items():
        body=(root/"dashboard-static-v24"/name).read_bytes()
        if sha(body)!=digest: raise ValueError(f"Exact archive mismatch: {name}")
        pins[path]=body
    assert pins[DOC] == (root/"site-comparison-v17/working-inputs/bootstrap-dashboard.html").read_bytes()
    result={"schema":1,"url":ORIGIN+DOC,"viewport":list(VIEW),"assets":{ORIGIN+k:sha(v) for k,v in pins.items()}}
    candidate_png=None
    for label in ("baseline","candidate"):
        zig=getattr(a,label)
        if zig:
            result[label], data = native(zig.resolve(strict=True),harness,pins,a.inkscape,out,label)
            if label=="candidate": candidate_png=data
    if a.chromium:
        chrome=a.chromium.resolve(strict=True)
        if sha(chrome.read_bytes())!=CHROMIUM_SHA: raise ValueError("Chromium pin mismatch")
        reference, result["chromium"] = chromium(chrome,pins)
        assert harness.png_size(reference)==VIEW
        if sha(reference) != BASELINE_REFERENCE_SHA:
            raise ValueError("Chromium differs from both historical scripts-off captures")
        if candidate_png:
            (out/"chromium.png").write_bytes(reference)
            left = Image.open(BytesIO(reference)).convert("RGB")
            right = Image.open(BytesIO(candidate_png)).convert("RGB")
            delta=ImageChops.difference(left,right)
            # Compare RGB pixels, not PNG compression or a summed channel count.
            different=sum(bool(any(px)) for px in delta.getdata())
            result["visual"]={"different_pixels":different,"total_pixels":VIEW[0]*VIEW[1],
                              "exact_rgb_equal":different==0}
            pair=Image.new("RGB",(2*VIEW[0],VIEW[1]))
            pair.paste(left,(0,0)); pair.paste(right,(VIEW[0],0))
            pair.save(out/"chromium-left-zig-right.png")
    (out/"report.json").write_text(json.dumps(result,indent=2)+"\n",encoding="utf-8")
    print(json.dumps({k:v.get("status") for k,v in result.items() if k in {"baseline","candidate"}}))

if __name__=="__main__":
    main()
