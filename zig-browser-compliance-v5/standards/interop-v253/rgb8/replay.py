#!/usr/bin/env python3
"""Compare an authored, pinned square RGB8 CSS paint through the real CLI."""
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
p.add_argument('assets',type=Path)
p.add_argument('--out',type=Path,required=True)
a=p.parse_args()
def sha(b): return sha256(b).hexdigest()
assert sha(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
LIGHT=(a.assets/'meta-gradient.png').read_bytes()
DARK=(a.assets/'meta-gradient-dark.png').read_bytes()
assert sha(LIGHT)=='19576844b19b7d7c550b4e85bd1ac90e03e664041939b39051fc925c499a53f5'
assert sha(DARK)=='cb156e89c95317463bc768758cc474a09151856bade4821bcc23b3cccdecdea0'
def encode(src,mode):
    file=BytesIO()
    Image.open(BytesIO(src)).convert(mode).save(file,format='PNG',optimize=True)
    return file.getvalue()
ORIGIN='https://capture.example'
DOC='/test'
CSS='/test.css'
PNG='/asset.png'
HTML=b'<!doctype html><html lang="en"><head><link rel="stylesheet" href="/test.css"></head><body><div class="probe"></div></body></html>'
BASE='body{margin:0;background:#2565ad}.probe{display:block;width:45px;height:80px;margin:5px 0 0 7px;padding:0;background-image:url(/asset.png);background-position:center;background-size:100% 100%;background-repeat:no-repeat}'
cases=[
    ('light',LIGHT,'','',None,None,True),
    ('dark',DARK,'','',None,None,True),
    ('winner-none',LIGHT,'.probe{background-image:none}','',None,None,False),
    ('clip-radius',LIGHT,'.probe{border-radius:1px}','',None,None,None),
    ('wrong-size',LIGHT,'.probe{width:44px}','',None,None,None),
    ('fractional',LIGHT,'.probe{margin-left:7.25px}','',None,None,None),
    ('ancestor-effect',LIGHT,'body{opacity:.5}','',None,None,None),
    ('active-image-rendering',LIGHT,'@supports (image-rendering:pixelated){body{image-rendering:pixelated}}','',None,None,None),
    ('inline-image-rendering',LIGHT,'','<body style="image-rendering:pixelated">',None,None,None),
    ('unowned-pseudo',LIGHT,'.probe::after{content:"";display:block;width:45px;height:80px;background:url(/asset.png) center/100% 100% no-repeat}','',None,None,None),
    ('indexed-not-rgb8',encode(LIGHT,'P'),'','',None,None,None),
    ('alpha-not-rgb8',encode(LIGHT,'RGBA'),'','',None,None,None),
    ('bad-mime',LIGHT,'','','text/plain',None,None),
    ('bad-sha',LIGHT,'','',None,True,None),
]
rows=[]
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium.resolve(strict=True)),chromium_sandbox=True,
            args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    ctx=browser.new_context(offline=True,service_workers='block',java_script_enabled=False,
          viewport={'width':64,'height':96},device_scale_factor=1)
    for name,body,extra,body_attr,mime,bad_sha,expected in cases:
        html=HTML.replace(b'<body>',body_attr.encode()) if body_attr else HTML
        sheet=(BASE+extra).encode()
        routes={DOC:('text/html',html),CSS:('text/css',sheet),PNG:(mime or 'image/png',body)}
        seen=[]
        class Local(BaseHTTPRequestHandler):
            def log_message(self,*_): pass
            def do_GET(self):
                seen.append(self.path)
                route=routes.get(self.path)
                if route is None:
                    self.send_error(404);return
                media,data=route
                self.send_response(200)
                self.send_header('Content-Type',media)
                self.send_header('Content-Length',str(len(data)))
                self.end_headers()
                self.wfile.write(data)
        binding=sha(b'offline-css-image-capture/v1\0'+b''.join(pack('<Q',len(x))+x for x in (ORIGIN.encode(),DOC.encode(),html,sheet)))
        pin=sha(body)
        if bad_sha: pin=('f' if pin[0]!='f' else 'e')+pin[1:]
        with ThreadingHTTPServer(('127.0.0.1',0),Local) as server:
            th=Thread(target=server.serve_forever,kwargs={'poll_interval':.05},daemon=True)
            th.start()
            try:
                result=subprocess.run([str(a.renderer.resolve(strict=True)),str(server.server_port),'--document-path',DOC,
                    '--capture-origin',ORIGIN,'--capture-sheet',CSS,'--certify-static','--fixed-first-frame',
                    '--standards-body-flow','--viewport','64','96','--capture-image-input',binding,
                    '--expect-image-rgb8-png',PNG,pin,str(len(body))],capture_output=True,timeout=15)
            finally:
                server.shutdown();th.join()
        row={'case':name,'requests':seen,'code':result.returncode,'native_bytes':len(result.stdout),
             'diagnostic':result.stderr.decode().splitlines()[-1:] if result.stderr else []}
        rows.append(row)
        assert seen[:2]==[DOC,CSS],row
        if expected is None:
            assert result.returncode!=0 and not result.stdout,row
            continue
        assert result.returncode==0,row
        assert seen==[DOC,CSS,PNG],row
        q=json.loads(result.stdout)
        xml=q['svg']
        assert not q['actions']
        root=ElementTree.fromstring(xml)
        nodes=[e for e in root.iter() if e.get('data-kind')=='owned-rgb8-background']
        assert len(nodes)==int(expected),row
        if expected:
            node=nodes[0]; assert [node.get(k) for k in ('x','y','width','height')]==['7','5','45','80']
            href=node.get('href'); assert href.startswith('data:image/png;base64,')
            weak=Image.open(BytesIO(b64decode(href.split(',')[1],validate=True))).convert('RGB')
            assert weak.size==(45,80)
        page=ctx.new_page()
        def captured(r):
            u=urlsplit(r.request.url)
            if u.scheme!='https' or u.netloc!='capture.example' or u.path not in routes:
                r.abort(); return
            media,data=routes[u.path]
            r.fulfill(status=200,body=data,content_type=media)
        page.route('**/*',captured)
        assert page.goto(ORIGIN+DOC,wait_until='load').ok
        expected_img=Image.open(BytesIO(page.screenshot(animations='disabled'))).convert('RGB')
        page.close()
        with TemporaryDirectory(prefix='native-rgb8-verification-') as td:
            d=Path(td)
            (d/'native.svg').write_text(xml)
            subprocess.run(['inkscape',str(d/'native.svg'),'--batch-process','--export-area-page','--export-type=png',
                '--export-filename='+str(d/'native.png')],check=True,capture_output=True,timeout=10)
            whole=Image.open(d/'native.png').convert('RGB')
        assert whole.size==expected_img.size==(64,96)
        assert whole.tobytes()==expected_img.tobytes(),(name,'whole RGB differs',sum(x!=y for x,y in zip(whole.getdata(),expected_img.getdata())))
        row.update(pixels=6144,full_rgb_sha256=sha(whole.tobytes()))
        if expected:
            expected_crop=expected_img.crop((7,5,52,85))
            assert weak.tobytes()==expected_crop.tobytes()
            row.update(tile_pixels=3600,tile_rgb_sha256=sha(weak.tobytes()),image_source_sha256=sha(body))
    ctx.close()
    browser.close()
a.out.write_text(json.dumps({'scope':'authored RGB8 receivers, separate from unavailable archived React resource','cases':rows},indent=2)+'\n')
print(json.dumps(rows,indent=2))
