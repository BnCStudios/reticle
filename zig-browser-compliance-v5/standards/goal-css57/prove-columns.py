#!/usr/bin/env python3
"""Compare authored column geometry and the original XHTML endpoint with pinned Chromium."""
import argparse
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

CHROME_SHA="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
WPT="87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
AHEM_CSS="5d8b9526d7be573871022125d5ec44f4893e4d851c26ab3fb6df44219422111c"
AHEM_TTF="b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448"
ORIGINAL="css/css-multicol/multicol-fill-auto-001.xht"
BOLD="/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"
REGULAR="/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"
RED=(255,0,0)
GREEN=(0,128,0)
LIME=(0,255,0)
BLUE=(0,0,255)
BLACK=(0,0,0)
WHITE=(255,255,255)

def sha(raw):
    return sha256(raw).hexdigest()

def xhtml(css, html):
    return ('<html xmlns="http://www.w3.org/1999/xhtml"><head><link rel="stylesheet" href="/fonts/ahem.css"/>'
            '<style><![CDATA[body{margin:0}' + css + ']]></style></head><body>' + html + '</body></html>').encode()

def text_scene(css, text):
    return xhtml('#C{font:20px/1 Ahem;color:black;orphans:1;widows:1;' + css + '}',
                 '<div id="C">' + text + '</div>')

def block_scene(col, child, items):
    return xhtml(f'#C{{{col}}}' + child, '<div id="C">' + items + '</div>')

def make_cases():
    items = '<div id="A"/><div id="B"/><div id="D"/>'
    return {
       'sequential-text': (text_scene('width:180px;height:40px;column-count:2;column-gap:20px;column-fill:auto', 'XXXX XXXX XXXX XXXX XXXX'), None, {(10,10):BLACK,(10,55):WHITE,(105,10):BLACK,(105,30):BLACK,(205,10):BLACK,(90,10):WHITE}),
       'balance-normal-gap-and-preferred-width': (text_scene('width:180px;columns:3 70px;column-gap:normal', 'XXXX XXXX XXXX XXXX'), None, {(5,10):BLACK,(5,30):BLACK,(5,50):WHITE,(110,10):BLACK,(90,10):WHITE}),
       'balance-uniform-with-widows': (xhtml('#C{font:20px/1 Ahem;color:black;width:220px;columns:3;column-gap:20px}', '<div id="C">XXX XXX XXX XXX XXX XXX</div>'), None, {(10,50):WHITE,(90,30):BLACK,(170,10):BLACK}),
       'forced-overflow-painted-third': (block_scene('width:100px;columns:2;column-gap:0;background:green',
               '#A{height:100px}#B{break-before:column;height:90px}#D{break-before:column;height:10px;background:blue}', items),
               {'#C':[[0,0,100,100]], '#D':[[100,0,50,10]]}, {(105,5):BLUE,(105,25):WHITE,(95,95):GREEN}),
       'split-solid-leaf-across-gutter': (block_scene('width:210px;height:60px;columns:2;column-fill:auto;column-gap:10px',
               '#A{height:20px;background:red}#B{height:75px;background:blue}#D{height:10px;background:lime}', items),
               {'#B':[[0,20,100,40],[110,0,100,35]], '#D':[[110,35,100,10]]}, {(10,10):RED,(10,55):BLUE,(115,30):BLUE,(115,40):LIME,(105,25):WHITE}),
       'balanced-rule-covers-fixed-height': (text_scene('width:180px;height:100px;column-count:2;column-gap:20px;column-rule:4px solid blue', 'XXXX XXXX XXXX XXXX'), None, {(90,10):BLUE,(90,50):BLUE,(110,30):BLACK}),
       'solid-rule-paint-before-line-ink': (text_scene('width:180px;height:40px;column-count:2;column-gap:20px;column-fill:auto;column-rule:4px solid red', 'XXXX XXXX XXXX'), None, {(90,10):RED,(90,35):RED,(90,45):WHITE,(80,15):WHITE}),
       'solid-rule-only-between-present-columns': (text_scene('width:280px;height:40px;column-count:3;column-gap:20px;column-fill:auto;column-rule:4px solid red', 'XXXX XXXX XXXX'), None, {(90,10):RED,(190,10):WHITE}),
       'avoid-moves-whole-leaf': (block_scene('width:210px;height:60px;columns:2;column-fill:auto;column-gap:10px',
               '#A{height:30px;background:red}#B{height:40px;background:blue;break-inside:avoid-column}#D{height:10px;background:lime}', items),
               {'#B':[[110,0,100,40]], '#D':[[110,40,100,10]]}, {(10,35):WHITE,(115,30):BLUE}),
    }

class Origin(BaseHTTPRequestHandler):
    def log_message(self, *_): pass
    def do_GET(self):
        route = self.path
        if route not in self.server.routes:
            self.send_error(404)
            return
        raw,mime=self.server.routes[route]
        self.send_response(200)
        for key,value in {
             'Content-Type':mime, 'Content-Length':str(len(raw)),
             'Content-Security-Policy':"default-src 'none'; style-src 'self' 'unsafe-inline'; font-src 'self'; base-uri 'none'; sandbox allow-same-origin",
             'Cache-Control':'no-store',
             'X-Content-Type-Options':'nosniff',
        }.items():
            self.send_header(key,value)
        self.end_headers()
        self.wfile.write(raw)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--workspace', type=Path, required=True)
    p.add_argument('--candidate', type=Path, required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--save-images', type=Path)
    a=p.parse_args()
    chrome=next((a.workspace/'chromium-reference-local/browsers').rglob('chrome-headless-shell-linux64/chrome-headless-shell'))
    assert sha(chrome.read_bytes())==CHROME_SHA
    wpt=a.workspace/'wpt-css-corpus-v12'/f'wpt-{WPT}'
    css=(wpt/'fonts/ahem.css').read_bytes()
    ttf=(wpt/'fonts/Ahem.ttf').read_bytes()
    assert sha(css)==AHEM_CSS and sha(ttf)==AHEM_TTF
    original=(wpt/ORIGINAL).read_bytes()
    src=subprocess.run(['git','-C',str(a.workspace/'chromium-reference-local/wpt-official-v7/source'),'rev-parse',WPT+':'+ORIGINAL],
                       check=True,capture_output=True,text=True).stdout.strip()
    from hashlib import sha1
    assert sha1(b'blob '+str(len(original)).encode()+b'\0'+original).hexdigest()==src
    cases=make_cases()
    cases['unchanged-sequential-original-endpoint']=(original,None,{})
    refusals={
        'unsupported-inline-action':b'<!doctype html><style>div{width:180px;height:40px;columns:2;gap:20px}</style><div>A <a href="/elsewhere">Link</a></div>',
        'unproved-widow-relaxation':xhtml('#C{font:20px/1 Ahem;width:220px;columns:3;column-gap:20px}', '<div id="C">XXX XXX XXX XXX XXX</div>'),
        'column-span-outside-proven-profile':block_scene('width:180px;columns:2;gap:20px','#B{column-span:all}','<div id="B"/>'),
        'fractional-horizontal-width':text_scene('width:181px;columns:2;gap:20px','XXXX XXXX'),
    }
    native_sha=sha(a.candidate.read_bytes())
    server=ThreadingHTTPServer(('127.0.0.1',0),Origin)
    server.routes={'/fonts/ahem.css':(css,'text/css'),'/fonts/Ahem.ttf':(ttf,'font/ttf')}
    for name,(raw,_,_) in cases.items():
        route='/'+(ORIGINAL if name.startswith('unchanged-') else 'fixture/'+name+'.xht')
        server.routes[route]=(raw,'application/xhtml+xml; charset=utf-8')
    thread=Thread(target=server.serve_forever,daemon=True)
    thread.start()
    origin=f'http://127.0.0.1:{server.server_port}'
    flags=[str(a.candidate),'snapshot','--viewport','800','600','--certify-static','--standards-body-flow','--static-xhtml',
           '--font-regular',REGULAR,'--font-bold',BOLD,'--wpt-ahem-css',str(wpt/'fonts/ahem.css'),'--wpt-ahem-font',str(wpt/'fonts/Ahem.ttf')]
    output={}
    declined={}
    try:
        with sync_playwright() as pw, TemporaryDirectory(prefix='pure-zig-multicol-proof-') as td:
            browser=pw.chromium.launch(executable_path=str(chrome),headless=True,chromium_sandbox=True,args=[
                '--disable-sync','--disable-background-networking','--no-first-run','--no-default-browser-check',
                '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1'])
            context=browser.new_context(viewport={'width':800,'height':600},device_scale_factor=1,
                                        service_workers='block',java_script_enabled=False)
            request_log=[]
            denied=[]
            def route(r):
                if r.request.method=='GET' and r.request.url.startswith(origin+'/') and r.request.url[len(origin):] in server.routes:
                    request_log.append(r.request.url[len(origin):]); r.continue_()
                else:
                    denied.append(r.request.url); r.abort()
            context.route('**/*',route)
            for name,(raw,rects,samples) in cases.items():
                request_log.clear()
                route_path='/'+(ORIGINAL if name.startswith('unchanged-') else 'fixture/'+name+'.xht')
                page=context.new_page()
                reply=page.goto(origin+route_path,wait_until='load',timeout=8000)
                assert reply.ok and page.locator('parsererror').count()==0 and route_path in request_log and not denied
                chrome_png=page.screenshot(timeout=8000,animations='disabled')
                assert '/fonts/Ahem.ttf' in request_log or rects is not None
                expected_rects={} if rects is None else {
                    sel:page.locator(sel).evaluate('(e) => Array.from(e.getClientRects(), r=>[r.x,r.y,r.width,r.height])')
                    for sel in rects
                }
                page.close()
                native=subprocess.run(flags,input=raw,capture_output=True,timeout=8)
                record={'source_sha256':sha(raw),'chromium_rects':expected_rects, 'authored_expected_rects':rects,
                        'chromium_rects_match':rects is None or expected_rects==rects,'native_error':None}
                if native.returncode:
                    record['native_error']=native.stderr.decode(errors='replace')
                    output[name]=record
                    continue
                snap=json.loads(native.stdout)
                svg=Path(td)/'native.svg'
                png=Path(td)/'native.png'
                svg.write_text(snap['svg'])
                subprocess.run(['/usr/bin/inkscape',str(svg),'--export-area-page','--export-filename='+str(png)],
                               capture_output=True,check=True,timeout=15)
                native_png=png.read_bytes()
                left=Image.open(BytesIO(chrome_png)).convert('RGB')
                right=Image.open(BytesIO(native_png)).convert('RGB')
                box=ImageChops.difference(left,right).getbbox()
                record.update(chromium_pixel_sha256=sha(left.tobytes()),native_pixel_sha256=sha(right.tobytes()),
                              diff_bounds=box,pixel_exact=box is None,action_count=len(snap['actions']),
                              pixel_samples=[{'xy':point,'expected':color,'chrome':left.getpixel(point),'zig':right.getpixel(point)}
                                             for point,color in samples.items()])
                output[name]=record
                if a.save_images:
                    a.save_images.mkdir(parents=True,exist_ok=True)
                    (a.save_images/(name+'-chromium.png')).write_bytes(chrome_png)
                    (a.save_images/(name+'-zig.png')).write_bytes(native_png)
            browser.close()
        for name,raw in refusals.items():
            active = [("--recover-static-html" if token == "--static-xhtml" else token) for token in flags] if name=="unsupported-inline-action" else flags
            native=subprocess.run(active,input=raw,capture_output=True,timeout=8)
            declined[name]={'refused_atomically':native.returncode==1 and not native.stdout,
                            'reason':native.stderr.decode(errors='replace').splitlines()[-1]}
    finally:
        server.shutdown();server.server_close();thread.join()
    assert sha(a.candidate.read_bytes())==native_sha
    report={'authored_only_except_single_unchanged_endpoint':True,'earns_wpt_credit':False,'native_sha256':native_sha,
            'chromium_sha256':CHROME_SHA,'wpt_revision':WPT,'original_blob':src,'cases':output,'declines':declined}
    a.output.write_text(json.dumps(report,indent=2)+'\n')
    matched=lambda r:r.get('pixel_exact') and r['chromium_rects_match'] and all(z['expected']==z['chrome']==z['zig'] for z in r['pixel_samples'])
    for name,result in output.items():
        print(name, bool(matched(result)), result.get('diff_bounds'), result.get('native_error'), flush=True)
    print(declined,flush=True)
    return int(not all(matched(r) for r in output.values()) or not all(r['refused_atomically'] for r in declined.values()))

if __name__=='__main__':raise SystemExit(main())
