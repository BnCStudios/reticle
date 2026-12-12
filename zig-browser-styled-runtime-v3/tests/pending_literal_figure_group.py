"""Three scoped owners: two real delayed known JPEGs and one independent literal PNG."""
import argparse
from binascii import crc32
import struct
import zlib
import importlib.util
import json
from pathlib import Path
from threading import Thread, Event
from contextlib import contextmanager
from queue import Queue
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import resource
import subprocess
import socket
import time

import pending_responsive_group as spec
fixture = spec.fixture
A, B, LITERAL = spec.A, spec.B, "/owned-figure.png"
def chunk(tag,data):
    return struct.pack(">I",len(data))+tag+data+struct.pack(">I",crc32(tag+data))

def known_authored_rgb():
    ihdr=struct.pack(">IIBBBBB",64,32,8,2,0,0,0)
    raster=(b"\0"+bytes((23,83,199))*64)*32
    return b"\x89PNG\x0d\x0a\x1a\x0a"+chunk(b"IHDR",ihdr)+chunk(b"IDAT",zlib.compress(raster))+chunk(b"IEND",b"")

PNG = known_authored_rgb()  # Author-control bytes only, never a publisher substitute.
FONT = "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"
FIGURE = b'<div class="holder"><figure><img width="64" height="32" sizes="64px" src="/owned-figure.png" alt="Owned fixture"></figure></div>'
HTML = spec.HTML.replace(b"</body>",FIGURE+b"</body>")
EARLY = spec.HTML.replace(b"<img",FIGURE+b"<img",1)
CSS = spec.CSS.replace(b"img {",b"body > img {") + b'''
body {font-family:"Noto Sans"; font-size:16px; line-height:20px}
.holder { display:block; position:relative; }
figure { margin:0; text-align:center; }
figure img { display:inline; vertical-align:baseline; max-width:100%; height:auto; }
'''
p=argparse.ArgumentParser(description=__doc__)
p.add_argument("--native",type=Path,required=True)
args=p.parse_args()
assert resource.getrlimit(resource.RLIMIT_STACK)==(8192*1024,)*2
assert fixture.sha(Path(FONT).read_bytes())=="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"

@contextmanager
def serve(html,css,early):
    paths=(A,B,LITERAL)
    requested={p:Event() for p in paths}; release={p:Event() for p in paths}
    wire=[]; marks={}
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_):pass
        def do_GET(self):
            path=self.path
            wire.append((path,self.headers.get("Accept","")))
            if path==fixture.DOCUMENT:
                body,mime=html,"text/html"
            elif path==fixture.SHEET:
                body,mime=css,"text/css"
            elif path in paths:
                requested[path].set()
                if not (early and path==LITERAL): release[path].wait(3)
                body,mime=(PNG,"image/png") if path==LITERAL else (fixture.JPEG,"image/jpeg")
            else:
                return
            self.send_response(200)
            self.send_header("Content-Type",mime)
            self.send_header("Content-Length",str(len(body)))
            if path==LITERAL:marks['headers_begin_monotonic_ns']=time.clock_gettime_ns(time.CLOCK_MONOTONIC)
            self.end_headers()
            if path==LITERAL:marks['headers_sent_monotonic_ns']=time.clock_gettime_ns(time.CLOCK_MONOTONIC)
            try:self.wfile.write(body)
            except (BrokenPipeError,ConnectionResetError):pass
    class Server(ThreadingHTTPServer):
        def process_request(self, request, address):
            # Observe original request order on the serial accept loop,
            # not scheduler order of asynchronous Python handlers. Serve
            # the literal response synchronously before later callbacks.
            timeout=request.gettimeout()
            request.settimeout(.2)
            until=time.monotonic()+.2
            try:
                while True:
                    head=request.recv(1024,socket.MSG_PEEK)
                    if b"\r\n" in head:
                        path=head.split(b" ",2)[1].decode("ascii")
                        break
                    if not head or time.monotonic()>=until:
                        raise RuntimeError("no complete bounded authored GET line")
                    time.sleep(.001)
            finally:
                request.settimeout(timeout)
            marks.setdefault("ordered_accepts",[]).append(
               [path,time.clock_gettime_ns(time.CLOCK_MONOTONIC)])
            if not early or path!=LITERAL:
                return super().process_request(request,address)
            try:self.finish_request(request,address)
            finally:self.shutdown_request(request)

    with Server(("127.0.0.1",0),Handler) as http:
        worker=Thread(target=http.serve_forever,kwargs={"poll_interval":0.03},daemon=True)
        worker.start()
        try:yield http.server_port,requested,release,wire,marks
        finally:
            for e in release.values():e.set()
            http.shutdown();worker.join(2)

def command(port,height,html,css,route=LITERAL,*,staged=True):
    out=fixture.cmd(str(args.native),port,height,html=html,stylesheet=css,pin=None,staged=False)
    for path in (B,A):
        out.extend(("--expect-image-jpeg-header",path,fixture.sha(fixture.JPEG),str(len(fixture.JPEG))))
        if staged: out.extend(("--trace-responsive-lease",path))
    if staged:
        return [*out,"--font-regular",FONT,"--trace-literal-png-lease",route]
    return [*out,"--font-regular",FONT,"--expect-figure-rgb-geometry",route,fixture.sha(PNG),str(len(PNG)),"64","32"]

def report_wait(fd,q):
    for row in fd:q.put(row)
    q.put(b"")

rows=[]
for height in (800,1000):
    with serve(HTML,CSS,False) as (port,_,release,wire,marks):
        for ev in release.values():ev.set()
        known=subprocess.run(command(port,height,HTML,CSS,staged=False),capture_output=True,timeout=8)
        assert known.returncode==0,(known.returncode,known.stderr)
        canonical=json.loads(known.stdout)
        assert canonical["schema"]=="zig-styled-browser/1" and canonical["certificate"]
        assert [path for path,_ in marks["ordered_accepts"]]==[fixture.DOCUMENT,fixture.SHEET,B,A,LITERAL],(wire,marks)
    with serve(HTML,CSS,False) as (port,requested,release,wire,marks):
        ran=subprocess.Popen(command(port,height,HTML,CSS),stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        q=Queue(maxsize=5)
        reader=Thread(target=report_wait,args=(ran.stdout,q),daemon=True);reader.start()
        try:
            line=q.get(timeout=8)
            assert line,ran.stderr.read().decode()
            first=json.loads(line)
            assert first["state"]=="in_flight_aperture" and first["layout_generation"]==1
            assert first["viewport"]=={"width":1280,"height":height}
            assert all(e.wait(.25) for e in requested.values()) and not any(e.is_set() for e in release.values())
            assert [path for path,_ in marks["ordered_accepts"]]==[fixture.DOCUMENT,fixture.SHEET,A,B,LITERAL],(wire,marks)
            assert len(wire)==5 and dict(wire)=={fixture.DOCUMENT:"text/html",fixture.SHEET:"text/css",A:"image/jpeg",B:"image/jpeg",LITERAL:"image/*"},wire
            assert [r["sequence"] for r in first["owners"]]==[1,2,3]
            png=first["owners"][-1]
            assert png["resource_kind"]=="literal_png" and png["upper_bound_px64"]["top"]>=1160*64
            assert not {"actions","body_geometry","certificate"}.intersection(first)
            assert first["native_paint_sha256"]==fixture.sha(first["svg"].encode()) and first["svg"]==canonical["svg"]
            release[LITERAL].set()
            rev=json.loads(q.get(timeout=5))
            assert rev["state"]=="generation_revoked" and rev["cause"]=="peer_ready" and rev["owners_revoked"]==first["owners"]
            release[B].set(); release[A].set()
            last=json.loads(q.get(timeout=5))
            assert ran.wait(timeout=5)==0,ran.stderr.read().decode()
            assert q.get(timeout=2)==b""
            assert last["state"]=="blocked" and "svg" not in last and last["invalidates_layout_generation"]==1
            by_order=last["owners_in_commit_order"]
            assert [leaf["state"] for leaf in by_order]==["verified_header","verified_header","unresolved_or_invalid"],by_order
            assert by_order[-1]["resource_kind"]=="literal_png" and not {"response_sha256","observed_width","observed_height"}.intersection(by_order[-1])
            rows.append(dict(viewport=height,native_private_raster_sha256=first["native_paint_sha256"],literal_ink_bound_px64=png["upper_bound_px64"],mode="late-opaque"))
        finally:
            if ran.poll() is None:ran.kill();ran.wait(2)
    for mode,html,css,route,early in (
        ("wrong-owner",HTML,CSS,"/elsewhere.png",False),
        ("same-literal-twice",HTML.replace(FIGURE,FIGURE+FIGURE),CSS,LITERAL,False),
        ("visible",EARLY,CSS.replace(b"1100px",b"100px"),LITERAL,False),
        ("nonbaseline",HTML,CSS.replace(b"vertical-align:baseline",b"vertical-align:top"),LITERAL,False),
    ):
        with serve(html,css,early) as (port,_,_,wire,_):
            child=subprocess.run(command(port,height,html,css,route),capture_output=True,timeout=8)
            assert child.returncode>0 and not child.stdout,(mode,child.returncode,child.stdout,child.stderr)
            assert [x for x,_ in wire]==[fixture.DOCUMENT,fixture.SHEET],(mode,wire)
            rows.append(dict(viewport=height,mode=mode,stdout_bytes=len(child.stdout),wire=wire))
    got_refusal=False
    # Our local server's response handler is asynchronous, not a proof that
    # reply bytes traversed the socket before native Linux CLOCK_MONOTONIC
    # readiness. Prove at least one genuine early refusal per aperture, and
    # independently reject any stale published sample in the live race.
    for attempt in range(8):
        with serve(EARLY,CSS,True) as (port,_,release,wire,marks):
            child=subprocess.run(command(port,height,EARLY,CSS),capture_output=True,timeout=8)
            assert [x for x,_ in marks['ordered_accepts']]==[fixture.DOCUMENT,fixture.SHEET,LITERAL,A,B],(height,attempt,marks,wire)
            assert {'headers_begin_monotonic_ns','headers_sent_monotonic_ns'} <= marks.keys()
            assert marks['headers_sent_monotonic_ns'] < marks['ordered_accepts'][3][1]
            if not child.stdout:
                assert child.returncode>0 and b"UnprovedResponsiveBatchObservation" in child.stderr, child.stderr
                got_refusal=True
                rows.append(dict(viewport=height,mode="proved-early-peer-zero-frame",wire=wire,stack_bytes=resource.getrlimit(resource.RLIMIT_STACK),**marks))
            else:
                result=[json.loads(x) for x in child.stdout.splitlines()]
                assert child.returncode==0 and len(result)==3
                assert [x['state'] for x in result]==['in_flight_aperture','generation_revoked','blocked']
                start,end=result[0]['observed_window_awake_ns']
                assert start<=end<marks['headers_begin_monotonic_ns'],(height,attempt,[start,end],marks)
                assert result[1]['cause']=='peer_ready' and result[1]['owners_revoked']==result[0]['owners']
                assert not {'svg','certificate','actions','body_geometry'}.intersection(result[2])
                rows.append(dict(viewport=height,mode="genuine-first-frame-then-actually-late-peer",wire=wire,
                    observed_window_awake_ns=[start,end],**marks))
        if got_refusal:break
    assert got_refusal, (height, "No genuine early transport refusal exercised")
print(json.dumps(rows,indent=2,sort_keys=True))
