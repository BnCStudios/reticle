#!/usr/bin/env python3
"""Closed authored scroll/body/paint control, no official CSS credit."""
from pathlib import Path
from tempfile import TemporaryDirectory
from PIL import Image
from playwright.sync_api import sync_playwright
import hashlib,io,json,subprocess,sys

engine,chrome,report=map(Path,sys.argv[1:4])
sha=lambda b:hashlib.sha256(b).hexdigest()
assert sha(chrome.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
cases={
    'paint-over-border-with-following-sibling':(
        'section{width:40px;height:24px;border-top:1px solid red;border-bottom:4px solid red}'
        'div{width:40px;height:8px;margin-top:20px;background:green}footer{width:20px;height:10px;background:blue}',
        '<section><div></div></section><footer></footer>',96,0,
        [[0,0,40,29],[0,21,40,8],[0,29,20,10],[0,0,128,39],96,0],
    ),
    'scroll-reach-without-displacing-parent':(
        'section{width:40px;height:24px;border:2px solid red}div{width:40px;height:76px;background:green}',
        '<section><div></div></section>',20,45,
        [[0,0,44,28],[2,2,40,76],None,[0,0,128,28],78,45],
    ),
    'translated-body-padding-in-scroll-extent':(
        'body{margin:4px;padding:3px}section{width:40px;height:24px;border:2px solid red}'
        'div{width:40px;height:76px;background:green}', '<section><div></div></section>',20,55,
        [[7,7,44,28],[9,9,40,76],None,[4,4,120,34],85,55],
    ),
}
files={}
with sync_playwright() as p, TemporaryDirectory(prefix='visible-block-overflow-') as t:
    browser=p.chromium.launch(executable_path=str(chrome),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--hide-scrollbars','--host-resolver-rules=MAP * ~NOTFOUND'])
    for name,(css,markup,h,scroll,want) in cases.items():
        raw=(f'<!doctype html><style>body{{margin:0}}{css}</style>'+markup).encode()
        ctx=browser.new_context(viewport={'width':128,'height':h},device_scale_factor=1,java_script_enabled=False,service_workers='block')
        ctx.route('**/*',lambda route:route.abort())
        page=ctx.new_page()
        page.set_content(raw.decode())
        page.evaluate('(s) => window.scrollTo(0,s)',scroll)
        got=page.evaluate('''() => {
          const doc = (q) => { const e=document.querySelector(q);if(!e)return null;
            const r=e.getBoundingClientRect();return [r.x,r.y+scrollY,r.width,r.height]; };
          return [doc('section'),doc('div'),doc('footer'),doc('body'),document.documentElement.scrollHeight,scrollY];
        }''')
        pix=lambda b:Image.open(io.BytesIO(b)).convert('RGB').tobytes()
        chrome_pix=pix(page.screenshot())
        ctx.close()
        proc=subprocess.run([str(engine),'snapshot','--viewport','128',str(h+scroll),'--certify-static','--standards-body-flow','--recover-static-html'],input=raw,capture_output=True,timeout=8,check=True)
        frame=json.loads(proc.stdout)
        svg=Path(t)/'box.svg';png=Path(t)/'box.png'
        svg.write_text(frame['svg'])
        subprocess.run(['/usr/bin/inkscape',str(svg),'--export-filename='+str(png)],capture_output=True,check=True,timeout=8)
        with Image.open(png) as raster:
            assert raster.size==(128,h+scroll)
            native=raster.convert('RGB').crop((0,scroll,128,scroll+h)).tobytes()
        body=[frame['body_geometry'][k] for k in ('x','y','width','height')]
        files[name]={'chromium_geometry':got,'expected_geometry':want,'native_body':body,
            'geometry_matches':got==want and body==want[3],
            'equal_rgb':native==chrome_pix,'zig_rgb_sha':sha(native),'chromium_rgb_sha':sha(chrome_pix)}
    browser.close()
data={'authored_only':True,'dpr':1,'native_capture':'fixed-px fixture rendered through lower clip edge and cropped; actual native scroll geometry checked in Zig units','native_sha256':sha(engine.read_bytes()),'chromium_sha256':sha(chrome.read_bytes()),'controls':files}
report.write_text(json.dumps(data,indent=2)+'\n')
print({k:[r['geometry_matches'],r['equal_rgb'],r['chromium_geometry']] for k,r in files.items()})
raise SystemExit(int(not all(x['geometry_matches'] and x['equal_rgb'] for x in files.values())))
