"""Separate active SOURCE art-direction product proof against real ordinary authored PNG/jpg known control."""
import argparse,io,json,resource,subprocess,threading
from pathlib import Path
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from queue import Queue
from PIL import Image
import pending_responsive_replay as old

p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--native',type=Path,required=True)
p.add_argument('--baseline-only',action='store_true')
a=p.parse_args()
assert resource.getrlimit(resource.RLIMIT_STACK)==(8192*1024,)*2
DOC,CSSPATH=old.DOCUMENT,old.SHEET
DIRECT='/direct.jpg';ACTIVE='/active-landscape.png';FALLBACK='/fallback-portrait.png';OTHER='/wide-unused.png';MARK='/opaque-picture-marker.svg'
PINS={DIRECT:(old.JPEG,'image/jpeg')}
S=io.BytesIO()
Image.new("RGBA",(800,400),(132,23,56,255)).save(S,format="PNG",optimize=True)
PINS[ACTIVE]=(S.getvalue(),'image/png')
BODY=b'<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8" viewBox="0 0 8 8"><path d="M0 0H8V8H0Z" fill="#2358d0"/></svg>'
FONT='/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf'
assert old.sha(Path(FONT).read_bytes())=='89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d'
HTML=(f'<!doctype html><html><head><title>Art direction</title><link rel="stylesheet" href="{CSSPATH}"></head>'
    '<body><div class="marker"></div><div class="spacer"></div>'
    f'<img class="direct" src="{DIRECT}" srcset="{DIRECT} 64w" sizes="64px" loading="lazy"><main>'
    '<div class="grid"><div class="item"><div class="holder"><picture>'
    f'<source media="(max-width: 1311px)" type="image/png" width="1400" height="700" srcset="{ACTIVE} 800w" sizes="680px">'
    f'<source media="(min-width: 1312px)" type="image/png" width="1400" height="1120" srcset="{OTHER} 800w" sizes="680px">'
    f'<img src="{FALLBACK}" srcset="{FALLBACK} 800w" sizes="680px" width="1400" height="1120" loading="lazy" alt="Fixture">'
    '</picture></div></div><div class="item"><div class="cell"></div></div></div></main></body></html>').encode()
CSS=(old.CSS.replace(b'img { display: block; width: 64px; height: 32px; }',b'')+
 f'''
.marker{{background-image:url("{MARK}");background-size:8px 8px;background-repeat:no-repeat}}
main{{display:block}}
.grid{{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));column-gap:12px}}
.item{{position:relative;display:flex;flex-direction:column}}
.holder{{display:block;order:1}}
.cell{{height:12px}}
img{{display:block;max-width:100%;height:auto}}
.direct{{width:64px;height:32px;max-width:none}}
'''.encode())
FLAGS=(('responsive_img',DIRECT),('ordered_picture',ACTIVE))
@contextmanager
def fixture(html,css,known):
    gate={route:threading.Event() for route in PINS}
    requests=[]; bodies=[]
    lock=threading.Lock()
    pending_observed=threading.Event()
    expected={(DIRECT,'image/*'),(ACTIVE,'image/*')}
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_):pass
        def do_GET(self):
            path=self.path
            with lock:
                requests.append((path,self.headers.get('Accept','')))
                if not known and expected.issubset(set(requests)):
                    pending_observed.set()
            if path==DOC:body,mime=html,'text/html'
            elif path==CSSPATH:body,mime=css,'text/css'
            elif path==MARK:body,mime=BODY,'image/svg+xml'
            elif path in PINS:
                if not known:gate[path].wait(4)
                body,mime=PINS[path]
            else:return
            self.send_response(200);self.send_header('Content-Type',mime);self.send_header('Content-Length',str(len(body)));self.end_headers()
            if path in PINS:
                if not known:return
                bodies.append(path)
            try:self.wfile.write(body)
            except (ConnectionResetError,BrokenPipeError):pass
    with ThreadingHTTPServer(('127.0.0.1',0),Handler) as server:
        t=threading.Thread(target=server.serve_forever,kwargs={'poll_interval':.03},daemon=True);t.start()
        try:yield server.server_port,gate,requests,bodies,pending_observed
        finally:
            for x in gate.values():x.set()
            server.shutdown();t.join(2)
def argv(port,height,html,css,known,flags=FLAGS):
    cmd=old.cmd(str(a.native),port,height,html=html,stylesheet=css,pin=None,staged=False)
    # The old ordered fixture does not need any trusted font to paint.
    # The private retained aperture has an explicit trusted-face profile.
    cmd+=['--font-regular',FONT,'--expect-image-svg',MARK,old.sha(BODY),str(len(BODY))]
    if known:
        cmd+=['--expect-image-jpeg-header',DIRECT,old.sha(PINS[DIRECT][0]),str(len(PINS[DIRECT][0])),
             '--expect-picture-png-geometry',ACTIVE,old.sha(PINS[ACTIVE][0]),str(len(PINS[ACTIVE][0])),'800','400']
    else:
        for kind,path in flags:cmd+=['--trace-opaque-image-lease',kind,path]
    return cmd

def read(fd,q):
    for row in fd:q.put(row)
    q.put(b'')

reports=[]
for h in (800,1000):
    with fixture(HTML,CSS,True) as (port,_,requests,bodies,_):
        known=subprocess.run(argv(port,h,HTML,CSS,True),capture_output=True,timeout=9)
        assert known.returncode==0,(known.returncode,known.stderr)
        if a.baseline_only:
            reports.append(dict(height=h,known_svg_sha=old.sha(json.loads(known.stdout)['svg'].encode()),wire=requests))
            continue
        canon=json.loads(known.stdout)['svg']
        assert bodies==[DIRECT,ACTIVE],bodies
    with fixture(HTML,CSS,False) as (port,gate,requests,bodies,pending_observed):
        child=subprocess.Popen(argv(port,h,HTML,CSS,False),stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        q=Queue(maxsize=5);t=threading.Thread(target=read,args=(child.stdout,q),daemon=True);t.start()
        try:
            line=q.get(timeout=8)
            assert line,child.stderr.read().decode()
            initial=json.loads(line)
            assert initial['state']=='in_flight_aperture' and initial['svg']==canon
            assert [r['kind'] for r in initial['owners']]==[k for k,_ in FLAGS]
            axes=initial['owners'][1]['bound_px64']
            assert axes['right']-axes['left']==634*64 and axes['bottom']-axes['top']==317*64
            # The child can publish before the fixture's handler threads are scheduled.
            # Wait only for real accepted requests, without releasing any response.
            assert pending_observed.wait(1.5),requests
            assert len(requests)==5 and set(requests[-2:])=={(DIRECT,'image/*'),(ACTIVE,'image/*')}
            gate[ACTIVE].set()
            rev=json.loads(q.get(timeout=5))
            assert rev['state']=='generation_revoked' and rev['cause']=='peer_ready'
            assert rev['lease_sha256']==initial['lease_sha256'] and not {'svg','status','response_sha256'}.intersection(rev)
            assert child.wait(timeout=5)==0 and not bodies and q.get(timeout=5)==b''
        finally:
            if child.poll() is None:child.kill();child.wait(2)
    controls=[]
    for label,html,flags in (
        ('missing_active_source_ratio',HTML.replace(b'width="1400" height="700"',b'',1),FLAGS),
        ('not_selected_fallback',HTML,(FLAGS[0],('ordered_picture',FALLBACK))),
        ('wrong_owner_kind',HTML,(FLAGS[0],('responsive_img',ACTIVE))),
    ):
        with fixture(html,CSS,False) as (port,_,wire,bodies,_):
            n=subprocess.run(argv(port,h,html,CSS,False,flags),capture_output=True,timeout=8)
            assert not n.stdout and n.returncode>0 and [i[0] for i in wire]==[DOC,CSSPATH,MARK] and not bodies,(label,wire,n.stderr)
            controls.append(dict(label=label,opaque_requests=0,stdout_bytes=0))
    reports.append(dict(height=h,ratio_tested=[1400,700],active_bounds=axes,exact_known_native_raster_sha=old.sha(canon.encode()),controls=controls))
print(json.dumps(reports,indent=2,sort_keys=True))
