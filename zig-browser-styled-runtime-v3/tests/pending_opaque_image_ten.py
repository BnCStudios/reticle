"""Authored independent ten-member scope fixture; not a modified real-site replay."""
import argparse,base64,hashlib,io,json,resource,socket,struct,subprocess,threading,time,zlib
from binascii import crc32
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
from queue import Queue

import pending_responsive_replay as old

p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--native',type=Path,required=True)
args=p.parse_args()
assert resource.getrlimit(resource.RLIMIT_STACK)==(8192*1024,)*2

A='/measured-direct.jpg'; FIG='/inline-figure.png'; MARK='/painted-anchor.svg'
DIRECT=[A,*[f'/compact-direct-{i}.jpg' for i in range(1,9)]]
INTENTS=[*(('responsive_img',v) for v in DIRECT[:3]),('literal_png',FIG),
         *(('responsive_img',v) for v in DIRECT[3:])]
PENDING={v for _kind,v in INTENTS}
# Material census pressure uses 23 untouched local positive pins in addition
# to the one actual visible painting anchor. This is not a website score.
DEPOT=[f'/depot/{i}.svg' for i in range(23)]
SVG=b'<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8" viewBox="0 0 8 8"><path d="M0 0H8V8H0Z" fill="#2358d0"/></svg>'
def png_chunk(tag,data):return struct.pack('>I',len(data))+tag+data+struct.pack('>I',crc32(tag+data))
FIGURE_PNG=(b'\x89PNG\x0d\x0a\x1a\x0a'+png_chunk(b'IHDR',struct.pack('>IIBBBBB',64,32,8,2,0,0,0))+
    png_chunk(b'IDAT',zlib.compress((b'\0'+bytes((23,83,199))*64)*32))+png_chunk(b'IEND',b''))
FONT='/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf'
assert old.sha(Path(FONT).read_bytes())=='89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d'
def child(src):
    return f'<img class="direct" src="{src}" srcset="{src} 64w" sizes="64px" loading="lazy" alt="Direct">'
parts=[*(child(path) for path in DIRECT[:3]),
    f'<div class="figure-holder"><figure><img width="64" height="32" sizes="64px" src="{FIG}" alt="Figure"></figure></div>',
    *(child(path) for path in DIRECT[3:])]
HTML=('<!doctype html><html><head><title>Opaque ordered owned images</title><link rel="stylesheet" href="/owned.css"></head>'
      '<body><div class="marker"></div><div class="spacer"></div>'+''.join(parts)+'</body></html>').encode()
CSS=b'''body{margin:0;background-color:#fff;font-family:"Noto Sans";font-size:16px;line-height:20px}
.marker{display:block;width:72px;height:24px;background-color:#d21d7d;background-image:url("/painted-anchor.svg");background-size:8px 8px;background-repeat:no-repeat}
.spacer{display:block;height:1100px}
.direct{display:block;width:64px;height:32px}
.figure-holder{display:block;position:relative}
figure{margin:0;text-align:center}
figure img{display:inline;vertical-align:baseline;max-width:100%;height:auto}
'''
def known_mats(all_depot):
 return [v for route in ([MARK]+DEPOT if all_depot else [MARK]) for v in ('--expect-image-svg',route,old.sha(SVG),str(len(SVG)))]
def material_img(path):
 return (FIGURE_PNG,'image/png') if path==FIG else (old.JPEG,'image/jpeg')

@contextmanager
def serve(html,css,*,mode):
    flags={path:threading.Event() for path in PENDING}
    receipt={'accepted':[],'headers_sent':{},'opaque_body_sent':[]}
    accepted_all=threading.Event()
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_):pass
        def do_GET(self):
            path=self.path
            if path==old.DOCUMENT:body,mime=html,'text/html'
            elif path==old.SHEET:body,mime=css,'text/css'
            elif path in (MARK,*DEPOT):body,mime=SVG,'image/svg+xml'
            elif path in PENDING:
                body,mime=material_img(path)
                if mode=='hold':flags[path].wait(4)
                elif mode=='early' and path!=A:flags[path].wait(4)
            else:return
            self.send_response(200)
            self.send_header('Content-Type',mime)
            self.send_header('Content-Length',str(len(body)))
            self.end_headers()
            if path in PENDING:
                receipt['headers_sent'][path]=time.clock_gettime_ns(time.CLOCK_MONOTONIC)
                # No data from any opaque exchange is made available in
                # authored live checks, even after headers become ready.
                if mode!='known':
                    return
                receipt['opaque_body_sent'].append(path)
            try:self.wfile.write(body)
            except (BrokenPipeError,ConnectionResetError):pass

    class Acceptor(ThreadingHTTPServer):
        # The local test app must accept the engine's existing explicitly
        # authorized 12 simultaneous no-read slots without kernel SYN
        # backoff from Python's default backlog. Not a browser cap change.
        request_queue_size = 16

        def process_request(self, request, address):
            until=time.monotonic()+.2
            timeout=request.gettimeout()
            request.settimeout(.2)
            try:
                while True:
                    packet=request.recv(1024,socket.MSG_PEEK)
                    if b'\r\n' in packet:break
                    if not packet or time.monotonic()>=until:raise RuntimeError('bounded authored GET not presented')
                    time.sleep(.0005)
                start=packet.split(b'\r\n',1)[0]
                method,path,_=start.decode('ascii').split()
                assert method=='GET'
            finally:
                request.settimeout(timeout)
            receipt['accepted'].append([path,time.clock_gettime_ns(time.CLOCK_MONOTONIC)])
            if path in PENDING and PENDING<=set(item[0] for item in receipt['accepted']):accepted_all.set()
            if mode!='early' or path!=A:return super().process_request(request,address)
            try:self.finish_request(request,address)
            finally:self.shutdown_request(request)

    with Acceptor(('127.0.0.1',0),Handler) as server:
        t=threading.Thread(target=server.serve_forever,kwargs={'poll_interval':.03},daemon=True);t.start()
        try:yield server.server_port, flags, receipt, accepted_all
        finally:
            for e in flags.values():e.set()
            server.shutdown();t.join(2)

def argv(port,height,html,css,*,pending=INTENTS,known=False,depot=True):
    cmd=old.cmd(str(args.native),port,height,html=html,stylesheet=css,pin=None,staged=False)
    cmd += ['--font-regular',FONT,*known_mats(depot)]
    if known:
        for slot in DIRECT:
            cmd.extend(('--expect-image-jpeg-header',slot,old.sha(old.JPEG),str(len(old.JPEG))))
        cmd+=['--expect-figure-rgb-geometry',FIG,old.sha(FIGURE_PNG),str(len(FIGURE_PNG)),'64','32']
    else:
        for kind,path in pending:
            cmd.extend(('--trace-opaque-image-lease',kind,path))
    return cmd

def incoming(fd,q):
    for line in fd:q.put(line)
    q.put(b'')

def assert_wire(receipt,ordered=INTENTS,*,known_depot=True):
    sequence=[z[0] for z in receipt['accepted']]
    assert sequence==[old.DOCUMENT,old.SHEET,MARK,*(DEPOT if known_depot else ()),*(v for _,v in ordered)],sequence

out=[]
for height in (800,1000):
    with serve(HTML,CSS,mode='known') as (port,_,receipt,_):
        # In the oracle all ten authentic authored bodies are available,
        # so its ordinary table contains one consumed paint asset + ten.
        # The untouched depot entries contribute no paint.
        base=subprocess.run(argv(port,height,HTML,CSS,known=True,depot=False),capture_output=True,timeout=10)
        assert base.returncode==0,base.stderr
        known_raster=json.loads(base.stdout)['svg']
    with serve(HTML,CSS,mode='hold') as (port,flags,receipt,accepted_all):
        cli=argv(port,height,HTML,CSS)
        process=subprocess.Popen(cli,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        q=Queue(maxsize=4);t=threading.Thread(target=incoming,args=(process.stdout,q),daemon=True);t.start()
        try:
            first=q.get(timeout=10)
            assert first,(process.stderr.read().decode(),receipt)
            aperture=json.loads(first)
            assert aperture['state']=='in_flight_aperture' and aperture['material_sha256'] and aperture['svg']==known_raster
            assert [y['kind'] for y in aperture['owners']]==[v for v,_ in INTENTS]
            assert [y['order'] for y in aperture['owners']]==list(range(1,11))
            assert not {'actions','certificate','body_geometry','response_status'}.intersection(aperture)
            assert len(set(y['request_sha256'] for y in aperture['owners']))==10
            # The engine has written the same actual sockets, but our bounded listener may still be accepting kernel backlog.
            assert accepted_all.wait(.35),receipt
            assert_wire(receipt)
            assert not receipt['headers_sent'] and not receipt['opaque_body_sent']
            flags[FIG].set()
            revoke=json.loads(q.get(timeout=5))
            assert revoke['state']=='generation_revoked' and revoke['lease_sha256']==aperture['lease_sha256'] and revoke['cause']=='peer_ready'
            assert not {'actions','certificate','body_geometry','response_status','svg','response_bytes'}.intersection(revoke)
            assert process.wait(timeout=5)==0 and q.get(timeout=5)==b'' and not receipt['opaque_body_sent']
            out.append(dict(height=height,state='all_ten_native_match_with_one_typed_revocation',
                          digest=old.sha(known_raster.encode()),known_material_count=24,actual_request_count=10))
        finally:
            if process.poll() is None:process.kill();process.wait(2)

    for label,css,offers,asked_doc in (
        ('visible_owner',CSS.replace(b'1100px',b'50px'),INTENTS,True),
        ('duplicate_authority',CSS,[*INTENTS,INTENTS[0]],False),
        ('kind_does_not_match_real_owner',CSS,[('ordered_picture',A),*INTENTS[1:]],True),
        ('does_not_alias_known_material',CSS,[('responsive_img',MARK),*INTENTS[1:]],False),
    ):
        with serve(HTML,css,mode='hold') as (port,_,receipt,_):
            result=subprocess.run(argv(port,height,HTML,css,pending=offers),capture_output=True,timeout=10)
            assert result.returncode>0 and not result.stdout and not receipt['headers_sent'],(label,result.stderr,receipt)
            assert [m[0] for m in receipt['accepted']]==([old.DOCUMENT,old.SHEET,MARK,*DEPOT] if asked_doc else [])
            out.append(dict(height=height,case=label,opaque_requests=0,stdout_bytes=0))
    refused=False
    for _ in range(6):
        with serve(HTML,CSS,mode='early') as (port,_,receipt,accepted_all):
            result=subprocess.run(argv(port,height,HTML,CSS),capture_output=True,timeout=10)
            assert accepted_all.wait(.35),(receipt,result.returncode,result.stderr)
            assert_wire(receipt)
            sent=receipt['headers_sent'][A]
            following=next(at for path,at in receipt['accepted'] if path==DIRECT[1])
            assert sent<following
            if not result.stdout:
                assert result.returncode>0 and b'UnprovedResponsiveBatchObservation' in result.stderr
                out.append(dict(height=height,case='proved_early_refused',actual_request_count=10,stdout_bytes=0))
                refused=True;break
            initial,terminal=[json.loads(x) for x in result.stdout.splitlines()]
            assert initial['observed_window_awake_ns'][1]<sent and terminal['cause']=='peer_ready'
    assert refused
print(json.dumps(out,indent=2,sort_keys=True))
