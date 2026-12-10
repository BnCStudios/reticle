#!/usr/bin/env python3
"""Actual fixed row in native first-frame CLI against pinned Chromium."""
import argparse,hashlib,io,json,math,re,subprocess
from itertools import product
from pathlib import Path
from PIL import Image,ImageChops
from playwright.sync_api import sync_playwright
CHROME='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
def sha(b):return hashlib.sha256(b).hexdigest()
def rgb(b):return Image.open(io.BytesIO(b)).convert('RGB').tobytes()
p=argparse.ArgumentParser(description=__doc__)
for key in ('chromium','renderer','output'):p.add_argument('--'+key,type=lambda s:Path(s).resolve(),required=True)
a=p.parse_args()
assert sha(a.chromium.read_bytes())==CHROME
start=Path(__file__).with_name('fixed-row.html').read_text()
base=[str(a.renderer),'snapshot','--certify-static','--fixed-first-frame','--standards-body-flow']
done=[]
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
        args=['--hide-scrollbars','--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
    c=browser.new_context(device_scale_factor=1,offline=True,java_script_enabled=False,service_workers='block')
    page,paint=c.new_page(),c.new_page()
    for W,H in [(180,120),(390,160),(1280,800)]:
        view={'width':W,'height':H}
        for surface,gap,border,icon in [('square','.255em','.3em',(16,16)),('square','.125em','.18em',(22,14)),
                                       ('square','.06em','.3em',(12,18)),('button-skin','.255em','.3em',(16,16))]:
            html=start.replace('margin-left:.255em',f'margin-left:{gap}').replace(':.3em solid',f':{border} solid')
            html=html.replace('width:16px;height:16px;margin:4px 0',f'width:{icon[0]}px;height:{icon[1]}px;margin:4px 0')
            if surface=='button-skin':html=html.replace('background:#623;color:white','background:#623;color:white;appearance:button')
            page.set_viewport_size(view); paint.set_viewport_size(view)
            page.set_content(html); expected=rgb(page.screenshot())
            geometry=page.evaluate("""() => {const box=id=>{const e=document.querySelector(id),r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height]};const p=getComputedStyle(document.querySelector('button'),'::after');return {button:box('button'),icon:box('.mark'),after:[p.marginLeft,p.borderTopWidth]};}""")
            got=subprocess.run([*base,'--viewport',str(W),str(H)],input=html.encode(),capture_output=True,timeout=20)
            if got.returncode:
                raise ValueError((W,surface,gap,border,icon,got.stderr.decode()))
            d=json.loads(got.stdout)
            names=[act['name'] for act in d['actions']]
            assert names==['Open panel'] and 'button "Open panel"' in page.locator('button').aria_snapshot()
            B=geometry['button']
            r=lambda x:math.floor(x+.5)
            assert d['actions'][0]['rect']==dict(zip(('x','y','width','height'),[r(B[0]),r(B[1]),r(B[0]+B[2])-r(B[0]),r(B[1]+B[3])-r(B[1])]))
            svg=re.search(r'<svg data-kind="svg-path-viewport" x="([^"]+)" y="([^"]+)" width="([^"]+)" height="([^"]+)" data-layout-x="([^"]+)" data-layout-y="([^"]+)"',d['svg'])
            px,py,w,h,lx,ly=map(float,svg.groups())
            assert [lx,ly,w,h]==geometry['icon'] and [px,py]==[r(lx),r(ly)],(d['svg'],geometry)
            paint.set_content('<style>body{margin:0}</style>'+d['svg'])
            actual=rgb(paint.screenshot())
            if actual!=expected:
                diff=ImageChops.difference(Image.frombytes('RGB',(W,H),actual),Image.frombytes('RGB',(W,H),expected))
                crop=diff.getbbox()
                count=sum(1 for px in diff.crop(crop).getdata() if any(px))
            else:crop=None;count=0
            done.append(dict(sha256=sha(html.encode()), viewport=(W,H),surface=surface,gap=gap,border=border,geometry=geometry,
                             action=d['actions'][0], rgb_expected=sha(expected),rgb_actual=sha(actual),exact_rgb=actual==expected,
                             differ=count,diff_rect=crop,native_sha256=sha(got.stdout)))
    c.close(); browser.close()

neg=[]
for key,body in [('paint-selector',start.replace('</style>','path{fill:red}</style>')),
    ('mixed-inline',start.replace('<span class=hidden>Open panel</span>','<span>Open panel</span>')),
    ('visible-menu',start.replace('class=closed','class="closed show"')),
    ('horizontal-scroll-container',start.replace('body {margin:0}','body {margin:0;overflow:hidden}')),
    ('unproved-center',start.replace('align-items:center','align-items:baseline')),
    ('small-viewport',start.replace('width:16px;height:16px','width:500px;height:16px')),
    ('missing-semantic-name',start.replace('aria-label="Open panel"','')),
    ('rounded-unproved-raster',start.replace('background:#623;color:white','background:#623;color:white;border-radius:6px')),
    ('half-pixel-caret-raster',start.replace('height:16px;margin:4px 0','height:11px;margin:4px 0')),
    ('one-pixel-caret-raster',start.replace(':.3em solid',':.045em solid')),
]:
    got=subprocess.run([*base,'--viewport','180','120'],input=body.encode(),capture_output=True,timeout=20)
    assert got.returncode and not got.stdout,(key,got.returncode)
    neg.append(dict(name=key, source=sha(body.encode()),reason=got.stderr.decode().splitlines()[-1]))
a.output.write_text(json.dumps(dict(reference=CHROME,renderer=sha(a.renderer.read_bytes()),rows=done,refusals=neg),indent=2)+'\n')
print('exact=',sum(row['exact_rgb'] for row in done),'/',len(done),'refusals=',len(neg))
assert all(row['exact_rgb'] for row in done), [(row['viewport'],row['surface'],row['gap'],row['differ'],row['diff_rect']) for row in done if not row['exact_rgb']]
