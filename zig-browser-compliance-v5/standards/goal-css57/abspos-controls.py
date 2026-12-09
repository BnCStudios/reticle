#!/usr/bin/env python3
"""Compare authored absolute-position geometry and RGB to pinned Chromium."""
import hashlib, io, json, re, subprocess, sys
from pathlib import Path
from tempfile import TemporaryDirectory
from PIL import Image
from playwright.sync_api import sync_playwright
W,H=800,600
engine,chrome,out=map(Path,sys.argv[1:4])
ahem=Path(sys.argv[4])
font_sha=hashlib.sha256((ahem/'Ahem.ttf').read_bytes()).hexdigest()
assert font_sha=='b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448'
chrome_sha=hashlib.sha256(chrome.read_bytes()).hexdigest()
assert chrome_sha=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
normal_font="/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"
assert hashlib.sha256(Path(normal_font).read_bytes()).hexdigest()=="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
prefix='<!doctype html><meta charset=utf-8>'
base='body{margin:0}#child{color:black;background:lime;position:absolute;}'
parent='#parent{position:relative;margin-left:10px;top:20px;width:180px;height:140px;padding:10px;border:10px solid blue}'
nested='<div id=parent><div id=child></div></div>'
top='<div id=child></div>'
sibling='<div id=child></div><div style="width:30px;height:30px;background:blue"></div>'
cases={
    'stretch-width-only': ('#child{left:30px;right:40px;top:50px;height:60px;padding:10px;border:2px solid red}',sibling,[30,50,730,84]),
    'stretch-height-only': ('#child{left:30px;top:50px;bottom:60px;width:40px;padding:10px;border:2px solid red}',top,[30,50,64,490]),
    'border-sizing-independent': ('#child{left:30px;top:50px;bottom:60px;width:40px;padding:10px;border:2px solid red;box-sizing:border-box}',top,[30,50,40,490]),
    'inset-zero-stretch-and-constraints': ('#child{inset:0;min-width:120px;max-width:240px;min-height:20px;max-height:99px}',top,[0,0,240,99]),
    'auto-width-empty': ('#child{left:30px;top:40px;height:20px;padding:10px;border:2px solid red}',top,[30,40,24,44]),
    'auto-width-empty-right': ('#child{right:30px;top:40px;height:20px;padding:10px;border:2px solid red}',top,[746,40,24,44]),
    'all-auto-margin-center': ('#child{inset:20px;width:140px;height:80px;margin:auto;padding:10px}',top,[320,250,160,100]),
    'asymmetric-auto-margin': ('#child{inset:20px;width:140px;height:80px;margin:10px 10px auto auto;padding:10px}',top,[610,30,160,100]),
    'overconstrained-auto-width': (parent+'#child{left:10px;right:20px;top:10px;height:20px;min-width:190px;margin:auto}',nested,[30,40,190,20]),
    'one-auto-inset-zeroes-margins': ('#child{right:40px;top:50px;width:140px;height:80px;margin:auto}',top,[620,50,140,80]),
    'percentage-margin-width-basis-with-percent-size': (parent+'#child{top:10%;right:10%;width:25%;height:25%;margin-top:10%;margin-right:5%;}',nested,[140,66,50,40]),
    'nested-content-edge-auto-inset': (parent+'#child{width:30px;height:40px}',nested,[30,40,30,40]),
    'original-cb-size-percent-not-inset-modified-size': (parent+'#child{inset:10%;width:50%;height:50%}',nested,[40,46,100,80]),
    'width-fit-content-text-over-available': ('#child{right:720px;top:20px;font:10px/10px Ahem}', '<div id=child>XXXX XXXX</div>',[0,20,80,20]),
    'width-fit-content-text-max-contribution': ('#child{left:30px;top:40px;font:10px/10px Ahem}', '<div id=child>XXXX XXXX</div>',[30,40,90,10]),
    'nested-relative-percentage-child-and-static-grandchild': (
        '#parent{position:relative;top:20px;left:10px;width:180px;height:100px;padding:4px;border:1px solid blue}'
        '#child{position:relative;top:25%;left:10%;height:40px;width:60px}'
        '#leaf{width:20px;height:10px;background:red}#other{width:30px;height:25px;background:black}',
        '<div id=parent><div id=child><div id=leaf></div></div></div><div id=other></div>',[33,50,60,40]),
    'normal-flow-index-remap-after-detached-box': (
        '#outside{position:absolute;left:8px;top:8px;width:30px;height:30px;background:red}'
        '#other{width:150px;height:60px;background:blue}#child{position:relative;left:12px;top:8px;width:32px;height:20px}',
        '<div id=outside></div><div id=other><div id=child></div></div>',[12,8,32,20]),
    'minimum-height-alone-does-not-create-percentage-basis': (
        '#parent{width:100px;min-height:100px;background:red}'
        '#child{position:relative;top:calc(10px + 10%);width:100px;height:100px}',
        nested,[0,0,100,100]),
    'relative-percent-uses-parent-resolved-percent-height': (
        'body{height:200px}#parent{width:100px;height:50%;background:red}'
        '#child{position:relative;top:50%;width:100px;height:35px}',
        nested,[0,50,100,35]),

}
def make(rules,markup,hfont=None):
    return prefix+('<link rel=stylesheet href="/fonts/ahem.css">' if hfont else '')+'<style>'+base+rules+'</style>'+markup
flags=['snapshot','--viewport',str(W),str(H),'--certify-static','--standards-body-flow','--recover-static-html']
font_flags=['--font-regular',normal_font,'--wpt-ahem-css',str(ahem/'ahem.css'),'--wpt-ahem-font',str(ahem/'Ahem.ttf')]
def rgb(bytes_):
    with Image.open(io.BytesIO(bytes_)) as im:
        assert im.size==(W,H)
        return im.convert('RGB').tobytes()
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from threading import Thread
pages={}
class Handler(BaseHTTPRequestHandler):
    def log_message(self,*_):pass
    def do_GET(self):
        entry=pages.get(self.path)
        if entry is None:self.send_error(404);return
        mime,raw=entry
        self.send_response(200)
        self.send_header("Content-Type",mime)
        self.send_header("Content-Security-Policy","default-src 'none'; style-src 'self' 'unsafe-inline'; font-src 'self'; base-uri 'none'; form-action 'none'; sandbox allow-same-origin")
        self.end_headers()
        self.wfile.write(raw)
http=ThreadingHTTPServer(('127.0.0.1',0),Handler)
thread=Thread(target=http.serve_forever,daemon=True);thread.start()
origin=f'http://127.0.0.1:{http.server_port}'
results={}
try:
    with sync_playwright() as pw, TemporaryDirectory(prefix='v57-abspos-controls-') as tmp:
        b=pw.chromium.launch(executable_path=str(chrome),chromium_sandbox=True,headless=True,args=['--disable-background-networking','--disable-sync','--no-first-run','--no-default-browser-check','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1'])
        for name,(rules,html,expected) in cases.items():
            use_font='Ahem' in rules
            body=make(rules,html,use_font).encode()
            pages.clear()
            pages['/control']=('text/html; charset=UTF-8',body)
            if use_font:
                pages['/fonts/ahem.css']=('text/css',(ahem/'ahem.css').read_bytes())
                pages['/fonts/Ahem.ttf']=('font/ttf',(ahem/'Ahem.ttf').read_bytes())
            ctx=b.new_context(viewport={'width':W,'height':H},device_scale_factor=1,java_script_enabled=False,service_workers='block')
            seen=set();denied=[]
            allow={origin+route for route in pages}
            def intercept(route):
                if route.request.method=='GET' and route.request.url in allow:
                    seen.add(route.request.url);route.continue_()
                else:
                    denied.append(route.request.url);route.abort()
            ctx.route('**/*',intercept)
            page=ctx.new_page()
            assert page.goto(origin+'/control').status==200
            pic=rgb(page.screenshot())
            bounds=page.locator('#child').bounding_box()
            got=list(bounds.values())
            assert not denied and seen==allow, (seen,denied)
            ctx.close()
            proc=subprocess.run([str(engine),*flags,*(font_flags if use_font else [])],input=body,capture_output=True,timeout=8)
            native=None;err=None;match=False
            if proc.returncode==0:
                svg=Path(tmp)/'scene.svg'; png=Path(tmp)/'scene.png'
                svg.write_text(json.loads(proc.stdout)['svg'])
                subprocess.run(['/usr/bin/inkscape',str(svg),'--export-filename='+str(png)],capture_output=True,check=True,timeout=8)
                native=rgb(png.read_bytes()); match=native==pic
            else:err=proc.stderr.decode().strip()
            results[name]={'chromium_rect':got,'expected_rect':expected,'same_geometry':got==expected,'equal_rgb':match,
                           'chromium_rgb_sha256':hashlib.sha256(pic).hexdigest(),'native_rgb_sha256':hashlib.sha256(native).hexdigest() if native else None,
                           'native_error':err}
        b.close()
finally:
    http.shutdown();http.server_close();thread.join()
declines={}
for label,rules in {
    'fractional-inline-auto-margin':'#child{inset:0;width:99px;height:20px;margin:auto}',
    'left-viewport-clipping':'#child{left:-5px;top:0;width:20px;height:20px}',
    'unsupported-alignment-kept-out':'#child{inset:0;justify-self:space-between;width:100px;height:20px}',
}.items():
    p=subprocess.run([str(engine),*flags],input=make(rules,top).encode(),capture_output=True,timeout=8)
    declines[label]={'atomic_refusal':p.returncode==1 and not p.stdout,'stderr':p.stderr.decode().strip()}
data={'authored_only':True,'native_sha256':hashlib.sha256(engine.read_bytes()).hexdigest(),'chromium_sha256':chrome_sha,'cases':results,'declines':declines}
out.write_text(json.dumps(data,indent=2)+'\n')
for k,v in results.items(): print(k,v['chromium_rect'],v['same_geometry'],v['equal_rgb'],v['native_error'])
print(declines)
raise SystemExit(not (all(v['same_geometry'] and v['equal_rgb'] for v in results.values()) and all(v['atomic_refusal'] for v in declines.values())))
