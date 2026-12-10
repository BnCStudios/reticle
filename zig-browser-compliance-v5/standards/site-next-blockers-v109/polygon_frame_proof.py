"""Pinned comparison of actual native first-frame polygon overlay with Chromium CSS."""
from argparse import ArgumentParser
from contextlib import contextmanager
from io import BytesIO
from pathlib import Path
import hashlib
import http.server
import json
import subprocess
import tempfile
import threading

from PIL import Image
from playwright.sync_api import sync_playwright

p=ArgumentParser()
for name in ("native","chromium","out"): p.add_argument("--"+name,type=Path,required=True)
a=p.parse_args()
sha=lambda b:hashlib.sha256(b).hexdigest()
pin='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert sha(a.chromium.read_bytes())==pin
origin='https://fixed-polygon.example'
h='<div id="lead"></div><div id="host"></div><div id="after"></div>'
shape='polygon(0 60%,25% 60%,25% 100%,60% 100%,60% 50%,80% 50%,80% 0,0 0)'
base='body{margin:0}#lead{height:8px;background:#777777}#host{position:relative;background:#eceef2;width:40px;height:19px}#after{height:5px;background:#aa3322}'
paint=f'#host::before{{content:"";position:absolute;display:block;left:0;right:0;bottom:0;top:-1px;height:20px;clip-path:{shape};background:#161616}}'
cases=[
    ('author-genuine-orthogonal-overlay',h,base+paint,True,True,False),
    ('fractional-vector-uses-snapped-backing',h,base.replace('width:40px;height:19px','width:41px;height:22px')+paint.replace('height:20px','height:23px'),True,True,True),
    ('closed-rectangle-shape',h,base+paint.replace(shape,'polygon(25% 25%,25% 75%,75% 75%,75% 25%)'),True,True,False),
    ('opaque-stacking-competing-child-holds',h.replace('id="host"></div>','id="host"><p>live child</p></div>'),base+paint,True,False,False),
    ('unproved-profile-holds',h,base+paint,False,False,False),
    ('ordinary-element-scope-holds',h,base+paint+f'#lead{{clip-path:{shape}}}',True,False,False),
    ('diagonal-shape-holds',h,base+paint.replace(shape,'polygon(0 0,100% 0,100% 100%,50% 50%)'),True,False,False),
]

@contextmanager
def server(routes):
    seen=[]
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self,*args): pass
        def do_GET(self):
            seen.append(self.path)
            result=routes.get(self.path)
            self.send_response(200 if result else 404)
            if result:
                self.send_header('Content-Type',result[0]);self.send_header('Content-Length',str(len(result[1])))
            self.end_headers()
            if result:self.wfile.write(result[1])
    h=http.server.ThreadingHTTPServer(('127.0.0.1',0),Handler)
    t=threading.Thread(target=h.serve_forever,daemon=True);t.start()
    try:yield h.server_port,seen
    finally:h.shutdown();h.server_close();t.join()

def context(b):
    return b.new_context(offline=True,java_script_enabled=False,service_workers='block',viewport={'width':128,'height':96})
rgb=lambda png:Image.open(BytesIO(png)).convert('RGB').tobytes()
report=[]
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    for name,markup,css,fixed,allowed,fractional in cases:
        html=f'<!doctype html><html lang="en"><head><link rel="stylesheet" href="/styles.css"></head><body>{markup}</body></html>'
        routes={'/replay':('text/html; charset=utf-8',html.encode()),'/styles.css':('text/css; charset=utf-8',css.encode())}
        with context(browser) as c:
            def fetch(route):
                value=routes.get(route.request.url.removeprefix(origin))
                if value:route.fulfill(status=200, content_type=value[0], body=value[1])
                else:route.abort()
            c.route('**/*',fetch)
            page=c.new_page()
            assert page.goto(origin+'/replay').ok
            css_png=page.screenshot()
        with server(routes) as (port,seen), tempfile.TemporaryDirectory() as home:
            path=Path(home)
            args=[str(a.native.resolve()),str(port),'--document-path','/replay','--capture-origin',origin,'--capture-sheet','/styles.css','--certify-static','--standards-body-flow','--viewport','128','96']
            if fixed: args+=['--fixed-first-frame']
            env={'HOME':home,'PATH':'/usr/bin:/bin','LC_ALL':'C.UTF-8'}
            r=subprocess.run(args,capture_output=True,stdin=subprocess.DEVNULL,env=env,cwd=home,timeout=35)
            assert seen==['/replay','/styles.css'],(name,seen,r.stderr)
            row={'name':name,'exit':r.returncode,'stderr':r.stderr.decode()}
            if allowed:
                assert r.returncode==0,(name,r.stderr)
                svg=json.loads(r.stdout)['svg']
                assert 'data-kind="clipped-orthogonal-overlay"' in svg
                native=path/'native.svg'; png=path/'native.png'; native.write_text(svg)
                subprocess.run(['inkscape',str(native),'--export-type=png','--export-area-page',f'--export-filename={png}'],check=True,capture_output=True,timeout=20,env=env)
                row['whole_rgb']=rgb(png.read_bytes())==rgb(css_png)
                if fractional:
                    with context(browser) as v:
                        vector=v.new_page()
                        vector.set_content('<!doctype html><style>body{margin:0}svg{display:block}</style>'+svg)
                        assert rgb(vector.screenshot())==rgb(css_png),(name,row)
                        row['native_vector_in_chromium_matches_css']=True
                else:
                    assert row['whole_rgb'],(name,row)
            else:
                assert r.returncode and not r.stdout,(name,r.stderr)
            report.append(row)
            print(name,r.returncode,row.get('whole_rgb'),flush=True)
    browser.close()
a.out.write_text(json.dumps({'native_sha256':sha(a.native.read_bytes()),'chromium_sha256':pin,'cases':report},indent=2)+'\n')
