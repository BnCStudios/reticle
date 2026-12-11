#!/usr/bin/env python3
"""Compare native authenticated identity and half-size CSS PNG crops, offline."""
from argparse import ArgumentParser
from base64 import b64decode
from hashlib import sha256
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from io import BytesIO
from pathlib import Path
from struct import pack
from tempfile import TemporaryDirectory
from threading import Thread
from urllib.parse import urlsplit
import json,subprocess
from xml.etree import ElementTree
from PIL import Image
from playwright.sync_api import sync_playwright

p=ArgumentParser(description=__doc__)
p.add_argument('renderer',type=Path)
p.add_argument('chromium',type=Path)
p.add_argument('--out',type=Path,required=True)
a=p.parse_args()
def sha(b): return sha256(b).hexdigest()
assert sha(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
SRC=(16,20)
matte=(37,101,173)
pattern=Image.new('RGB',SRC)
pattern.putdata([((x*29+y*19+13)%256,(x*41+y*7+47)%256,(x*17+y*61+59)%256) for y in range(SRC[1]) for x in range(SRC[0])])
buf=BytesIO()
pattern.save(buf,format='PNG')
PNG=buf.getvalue()
ORIGIN='https://capture.example'
DOC='/test'
SHEET='/test.css'
IMAGE='/asset.png'
HTML=b'<!doctype html><html lang="en"><head><link rel="stylesheet" href="/test.css"></head><body><div class="probe"></div></body></html>'
# x/y fixtures are expected used output, never sent as paint input.
cases=[
    ('initial-0-percent',23,25,'','no-repeat',None,(7,5,16,20),(0,0)),
    ('explicit-auto-auto',23,25,'background-size:auto auto;','no-repeat',None,(7,5,16,20),(0,0)),
    ('negative-left-top',23,25,'background-position:-3px -2px;','no-repeat',None,(7,5,13,18),(3,2)),
    ('owner-right-bottom-crop',11,13,'','no-repeat',None,(7,5,11,13),(0,0)),
    ('owner-left-top-crop',11,13,'background-position:right bottom;','no-repeat',None,(7,5,11,13),(5,7)),
    ('center-exact',24,26,'background-position:center;','no-repeat',None,(11,8,16,20),(0,0)),
    ('left-crop-relative',23,25,'background-position:17px 12px;','no-repeat',None,(24,17,6,13),(0,0)),
    ('fully-outside',23,25,'background-position:-30px 0;','no-repeat',None,False,None),
    ('fractional-center',23,25,'background-position:center;','no-repeat',None,None,None),
    ('fractional-offset',23,25,'background-position:-.25px 0;','no-repeat',None,None,None),
    ('repeat-held',23,25,'','repeat',None,None,None),
    ('rounded-held',23,25,'border-radius:1px;','no-repeat',None,None,None),
    ('ancestor-clip-held',23,25,'','no-repeat','body{overflow:hidden}',None,None),
    ('size-scaling-held',23,25,'background-size:20px auto;','no-repeat',None,None,None),
]
cases += [
    ('half-smaller-center',24,26,'background-size:8px 10px;background-position:center;','no-repeat',None,(15,13,8,10),(0,0)),
    ('half-signed-left-top',10,12,'background-size:8px 10px;background-position:-3px -2px;','no-repeat',None,(7,5,5,8),(3,2)),
    ('half-right-bottom-crop',6,7,'background-size:8px 10px;','no-repeat',None,(7,5,6,7),(0,0)),
    ('half-contain',8,14,'background-size:contain;background-position:center;','no-repeat',None,(7,7,8,10),(0,0)),
    ('half-cover',6,10,'background-size:cover;background-position:center;','no-repeat',None,(7,5,6,10),(1,0)),
    ('half-percentage',16,20,'background-size:50% 50%;','no-repeat',None,(7,5,8,10),(0,0)),
    ('half-aspect-auto',23,25,'background-size:auto 10px;','no-repeat',None,(7,5,8,10),(0,0)),
    ('explicit-identity',11,13,'background-size:16px 20px;','no-repeat',None,(7,5,11,13),(0,0)),
    ('fractional-contain-scale-held',9,20,'background-size:contain;','no-repeat',None,None,None),
    ('skewed-axis-held',23,25,'background-size:8px 20px;','no-repeat',None,None,None),
    ('half-fractional-center-held',23,25,'background-size:8px 10px;background-position:center;','no-repeat',None,None,None),
]
results=[]
with sync_playwright() as pw:
    br=pw.chromium.launch(executable_path=str(a.chromium.resolve(strict=True)),chromium_sandbox=True,
        args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    ctx=br.new_context(offline=True,service_workers='block',java_script_enabled=False,viewport={'width':64,'height':60},device_scale_factor=1)
    for case,w,h,css,repeat,ancestor,draw,source_offset in cases:
        rules=f'body{{margin:0;background:#2565ad}}.probe{{display:block;width:{w}px;height:{h}px;margin:5px 0 0 7px;padding:0;background-image:url(/asset.png);background-repeat:{repeat};{css}}}'+(ancestor or "")
        sheet=rules.encode()
        routes={DOC:('text/html',HTML),SHEET:('text/css',sheet),IMAGE:('image/png',PNG)}
        seen=[]
        class Local(BaseHTTPRequestHandler):
            def log_message(self,*_): pass
            def do_GET(self):
                seen.append(self.path)
                rec=routes.get(self.path)
                if rec is None: self.send_error(404); return
                media,data=rec
                self.send_response(200);self.send_header('Content-Type',media)
                self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
        binding=sha(b'offline-css-image-capture/v1\0'+b''.join(pack('<Q',len(x))+x for x in (ORIGIN.encode(),DOC.encode(),HTML,sheet)))
        with ThreadingHTTPServer(('127.0.0.1',0),Local) as server:
            t=Thread(target=server.serve_forever,kwargs={'poll_interval':.05},daemon=True);t.start()
            try:
                r=subprocess.run([str(a.renderer.resolve(strict=True)),str(server.server_port),
                    '--document-path',DOC,'--capture-origin',ORIGIN,'--capture-sheet',SHEET,'--certify-static',
                    '--fixed-first-frame','--standards-body-flow','--viewport','64','60','--capture-image-input',binding,
                    '--expect-image-rgb8-png',IMAGE,sha(PNG),str(len(PNG))],capture_output=True,timeout=15)
            finally:
                server.shutdown();t.join()
        row=dict(case=case,native_code=r.returncode,native_bytes=len(r.stdout),routes=seen,error=r.stderr.decode().splitlines()[-1:])
        results.append(row)
        if draw is None:
            assert r.returncode!=0 and not r.stdout,row
            continue
        assert r.returncode==0 and seen==[DOC,SHEET,IMAGE],row
        native=json.loads(r.stdout)
        assert not native['actions'],row
        svg=native['svg']
        images=[e for e in ElementTree.fromstring(svg).iter() if e.get('data-kind')=='owned-rgb8-background']
        assert len(images)==bool(draw),row
        if draw:
            image=images[0]
            assert [int(image.get(k)) for k in ('x','y','width','height')]==list(draw),row
            x,y,vw,vh=draw; sx,sy=source_offset
            raster=Image.open(BytesIO(b64decode(image.get('href').split(',')[1],validate=True))).convert('RGB')
            assert raster.size==(vw,vh),row
            if case.startswith('half-'):
                src=pattern.load()
                expected_pixels=[tuple(sum(src[(x+sx)*2+i,(y+sy)*2+j][c] for i in (0,1) for j in (0,1))//4
                    for c in (0,1,2)) for y in range(vh) for x in range(vw)]
                assert list(raster.get_flattened_data())==expected_pixels,row
            else:
                assert raster.tobytes()==pattern.crop((sx,sy,sx+vw,sy+vh)).tobytes(),row
            row.update(used_draw=draw,source_offset=source_offset,crop_rgb_sha256=sha(raster.tobytes()))
        pg=ctx.new_page()
        def route(t):
            u=urlsplit(t.request.url)
            if u.netloc!='capture.example' or u.scheme!='https' or u.path not in routes:
                t.abort(); return
            media,data=routes[u.path]; t.fulfill(status=200,body=data,content_type=media)
        pg.route('**/*',route)
        assert pg.goto(ORIGIN+DOC,wait_until='load').ok
        chrome=Image.open(BytesIO(pg.screenshot(animations='disabled'))).convert('RGB')
        pg.close()
        with TemporaryDirectory(prefix='rgb8-intrinsic-replay-') as td:
            d=Path(td); (d/'a.svg').write_text(svg)
            subprocess.run(['inkscape',str(d/'a.svg'),'--batch-process','--export-area-page','--export-type=png',
                '--export-filename='+str(d/'a.png')],check=True,capture_output=True,timeout=10)
            raster=Image.open(d/'a.png').convert('RGB')
        assert raster.size==chrome.size==(64,60)
        assert raster.tobytes()==chrome.tobytes(),(case,sum(x!=y for x,y in zip(raster.get_flattened_data(),chrome.get_flattened_data())))
        row.update(full_pixels=3840,rgb_sha256=sha(raster.tobytes()))
    br.close()
a.out.write_text(json.dumps(dict(scope='ordinary integral identity and exact half-size CSS backgrounds; no archived React coverage',fixture_pixels_sha256=sha(pattern.tobytes()),cases=results),indent=2)+'\n')
print('Positioned RGB8:',sum('full_pixels' in r for r in results),'whole-frame passes,',sum('full_pixels' not in r for r in results),'zero-byte holds')
