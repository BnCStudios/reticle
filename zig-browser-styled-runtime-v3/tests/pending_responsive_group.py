#!/usr/bin/env python3
"""Installed two-owner product receipt and real independent delayed Chromium."""
import argparse
import base64
import http.server
import io
import json
import os
import select
import subprocess
import threading
from contextlib import contextmanager
from pathlib import Path

import pending_responsive_replay as fixture

A, B = "/a.jpg", "/b.jpg"
DOC, CSS_PATH = fixture.DOCUMENT, fixture.SHEET
JPG, WIDTH, HEIGHTS = fixture.JPEG, fixture.WIDTH, fixture.HEIGHTS
original = fixture.HTML
opening = original.index(b"<img")
ending = original.index(b"</body>")
leaf = original[opening:ending]
HTML = original[:opening]+leaf.replace(fixture.IMAGE.encode(),A.encode())+leaf.replace(fixture.IMAGE.encode(),B.encode())+original[ending:]
CSS = fixture.CSS
SCHEMA = "zig-styled-browser/responsive-group-in-flight/1"
sha = fixture.sha


@contextmanager
def serve(css=CSS, *, delayed=True):
    sent = {path: threading.Event() for path in (A, B)}
    allow = {path: threading.Event() for path in (A, B)}
    wire = []

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            wire.append((self.path, self.headers.get("Accept", "")))
            if self.path == DOC:
                body, mime = HTML, "text/html"
            elif self.path == CSS_PATH:
                body, mime = css, "text/css"
            elif self.path in sent:
                sent[self.path].set()
                if delayed:
                    allow[self.path].wait(6)
                body, mime = JPG, "image/jpeg"
            elif self.path == "/favicon.ico":
                self.send_response(404)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            else:
                raise AssertionError(("unenrolled GET",self.path))
            self.send_response(200)
            self.send_header("Content-Type",mime)
            self.send_header("Content-Length",str(len(body)))
            self.end_headers()
            try:
                self.wfile.write(body)
            except BrokenPipeError:
                pass

    with http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as listener:
        worker=threading.Thread(target=listener.serve_forever,kwargs={"poll_interval":.03},daemon=True)
        worker.start()
        try:
            yield listener.server_address[1],sent,allow,wire
        finally:
            for item in allow.values():
                item.set()
            listener.shutdown()
            worker.join(2)


def cmd(exe, port, height, *, css=CSS, pins=(B,A), leases=(B,A)):
    base=fixture.cmd(str(exe),port,height,html=HTML,stylesheet=css,pin=None,staged=False)
    for path in pins:
        base.extend(("--expect-image-jpeg-header",path,sha(JPG),str(len(JPG))))
    for path in leases:
        base.extend(("--trace-responsive-lease",path))
    return base


def old_canonical(exe,height):
    with serve(delayed=False) as (port,_,_,wire):
        result=subprocess.run(cmd(exe,port,height,leases=()),capture_output=True,timeout=8)
        assert result.returncode==0,(result.returncode,result.stdout,result.stderr)
        assert list(x for x,_ in wire)==[DOC,CSS_PATH,B,A],wire
        return json.loads(result.stdout),sha(result.stdout.rstrip(b"\n"))


def read(proc, what):
    assert select.select([proc.stdout],[],[],6)[0],f"missing {what}"
    line=proc.stdout.readline()
    assert line,(what,proc.stderr.read().decode())
    row=json.loads(line)
    assert row["schema"]==SCHEMA
    return row


def installed(exe,height,mode,terminal,terminal_sha):
    pins=(A,) if mode=="one-unpinned" else (B,A)
    with serve() as (port,got,allow,wire):
        proc=subprocess.Popen(cmd(exe,port,height,pins=pins),stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=os.environ)
        try:
            first=read(proc,"in-flight aperture")
            assert first["state"]=="in_flight_aperture" and first["layout_generation"]==1
            assert all(got[p].wait(.25) and not allow[p].is_set() for p in (A,B))
            assert [p for p,_ in wire]==[DOC,CSS_PATH,A,B],wire
            assert wire[-2:]==[(A,"image/jpeg"),(B,"image/*" if mode=="one-unpinned" else "image/jpeg")],wire
            assert not {"actions","certificate","body_geometry","document_height"}.intersection(first)
            assert first["viewport"]=={"width":WIDTH,"height":height}
            assert first["svg"]==terminal["svg"] and first["native_paint_sha256"]==sha(first["svg"].encode())
            owners=first["owners"]
            assert len(owners)==2 and owners[0]["source_owner"]<owners[1]["source_owner"] and [x["sequence"] for x in owners]==[1,2]
            assert [x["upper_bound_px64"]["top"] for x in owners]==[1124*64,1156*64]
            assert len(set(x["owner_lease_sha256"] for x in owners))==2
            assert first["observed_window_awake_ns"][0]<=first["observed_window_awake_ns"][1]
            if mode!="timeout":
                allow[B].set() # reverse real response timing, not commit order
            revoked=read(proc,"revocation before A was delivered")
            assert revoked["state"]=="generation_revoked",revoked
            assert revoked["owners_revoked"]==owners and revoked["group_lease_sha256"]==first["group_lease_sha256"]
            assert revoked["invalidates_layout_generation"]==1
            assert revoked["cause"]==("exchange_deadline" if mode=="timeout" else "peer_ready")
            assert not allow[A].is_set() and "svg" not in revoked
            if mode!="timeout":
                allow[A].set()
            proc.wait(timeout=6)
            # readline may have read ahead into the next JSON row. Read
            # through the same buffered object, not communicate's fd loop.
            out,err=proc.stdout.read(),proc.stderr.read()
            assert proc.returncode==0,(out,err)
            final=json.loads(out)
            assert final["group_lease_sha256"]==first["group_lease_sha256"]
            assert [r["owner_lease_sha256"] for r in final["owners_in_commit_order"]]==[r["owner_lease_sha256"] for r in owners]
            assert [r["request_sha256"] for r in final["owners_in_commit_order"]]==[r["request_sha256"] for r in owners]
            assert [r["sequence"] for r in final["owners_in_commit_order"]]==[1,2]
            assert len(wire)==4,wire
            states=[r["state"] for r in final["owners_in_commit_order"]]
            if mode=="both-known":
                assert states==["verified_header","verified_header"],(final,err,wire)
                assert final["state"]=="native_initial_reflow" and final["layout_generation"]==2
                assert final["native_snapshot_sha256"]==terminal_sha and final["svg"]==terminal["svg"]
            else:
                assert final["state"]=="blocked" and "svg" not in final
                assert states==(["verified_header","unresolved_or_invalid"] if mode=="one-unpinned" else ["unresolved_or_invalid"]*2)
            return {"height":height,"mode":mode,"commit_order":states,"revocation":revoked["cause"]}
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(2)


def negatives(exe,height):
    cases=(("visible-owner",CSS.replace(b"1100px",b"100px"),(B,A),(B,A),True),
           ("touches",CSS.replace(b"1100px",str(height-24).encode()+b"px"),(B,A),(B,A),True),
           ("unselected-owner",CSS,(A,),("/not-selected.jpg",A),True),
           ("repeat-owner",CSS,(B,A),(A,A),False))
    for name, css, pins, leases, docs in cases:
        with serve(css,delayed=False) as (port,_,_,wire):
            r=subprocess.run(cmd(exe,port,height,css=css,pins=pins,leases=leases),capture_output=True,timeout=8)
            assert r.returncode!=0 and not r.stdout,(name,r.returncode,r.stdout,r.stderr)
            assert [p for p,_ in wire]==([DOC,CSS_PATH] if docs else []),(name,wire)
            yield {"height":height,"mode":name,"zero_image_requests":True}


def chrome(executable,height,native_svg):
    from PIL import Image,ImageChops
    from playwright.sync_api import sync_playwright
    with sync_playwright() as manager,serve() as (port,got,allow,wire):
        browser=manager.chromium.launch(executable_path=str(executable),chromium_sandbox=True,args=["--disable-background-networking"])
        try:
            page=browser.new_page(viewport={"width":WIDTH,"height":height},device_scale_factor=1)
            page.goto(f"http://127.0.0.1:{port}{DOC}",wait_until="domcontentloaded")
            assert all(got[p].wait(4) for p in (A,B)),wire
            def image_rows():
                return page.locator("img").evaluate_all("(xs)=>xs.map(e=>[e.getBoundingClientRect().y,e.width,e.height,e.complete,e.naturalWidth])")
            first=image_rows()
            assert first==[[1124,64,32,False,0],[1156,64,32,False,0]],first
            expected=page.screenshot()
            allow[B].set()
            page.wait_for_function("document.images[1].complete")
            middle=image_rows()
            assert middle[0]==first[0] and middle[1][-2:]==[True,64],middle
            allow[A].set()
            page.wait_for_function("document.images[0].complete")
            assert page.screenshot()==expected
            native=browser.new_page(viewport={"width":WIDTH,"height":height},device_scale_factor=1,offline=True)
            native.goto("data:image/svg+xml;base64,"+base64.b64encode(native_svg.encode()).decode())
            ours=native.screenshot()
            assert ImageChops.difference(Image.open(io.BytesIO(ours)).convert("RGB"),Image.open(io.BytesIO(expected)).convert("RGB")).getbbox() is None
            assert sorted(p for p,_ in wire if p!="/favicon.ico")==sorted([DOC,CSS_PATH,A,B]),wire
            return {"height":height,"native_whole_rgb_exact":True,"actual_owner_boxes_before_any_response":first,"reverse_delivery_observed":middle}
        finally:
            browser.close()


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--native",type=Path,required=True)
    parser.add_argument("--chromium",type=Path)
    parser.add_argument("--baseline-only",action="store_true")
    parser.add_argument("--output",type=Path)
    a=parser.parse_args()
    result={"document_sha256":sha(HTML),"css_and_document_sha256":fixture.capture_hash(HTML,CSS),"native":[],"chromium":[]}
    for height in HEIGHTS:
        terminal,canonical_sha=old_canonical(a.native,height)
        if not a.baseline_only:
            for mode in ("both-known","one-unpinned","timeout"):
                result["native"].append(installed(a.native,height,mode,terminal,canonical_sha))
            result["native"].extend(negatives(a.native,height))
        if a.chromium:
            result["chromium"].append(chrome(a.chromium,height,terminal["svg"]))
    encoded=json.dumps(result,indent=2,sort_keys=True)+"\n"
    if a.output:
        a.output.write_text(encoded)
    else:
        print(encoded,end="")


if __name__=="__main__":
    main()
