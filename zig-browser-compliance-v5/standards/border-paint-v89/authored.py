"""Cross-engine witness for double and stock neutral beveled border stripe geometry."""
import argparse,hashlib,io,importlib.util,json
from pathlib import Path
from tempfile import TemporaryDirectory
from PIL import Image
from playwright.sync_api import sync_playwright
a=argparse.ArgumentParser(description=__doc__)
for key in ('standards','chromium','native','output'): a.add_argument('--'+key,type=Path,required=True)
a=a.parse_args()
spec=importlib.util.spec_from_file_location('guard',a.standards/'goal-css45/values-reftests.py')
guard=importlib.util.module_from_spec(spec);spec.loader.exec_module(guard)
w=guard.wpt
sha=lambda data:hashlib.sha256(data).hexdigest()
assert sha(a.chromium.read_bytes())==guard.CHROME_SHA
fonts=Path('/usr/share/fonts/truetype/noto')
profile=('--certify-static','--standards-body-flow','--recover-static-html','--font-regular',str(fonts/'NotoSans-Regular.ttf'),'--font-bold',str(fonts/'NotoSans-Bold.ttf'))
rows=[]
with sync_playwright() as pw, TemporaryDirectory() as tmp:
 browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--no-first-run','--host-resolver-rules=MAP * ~NOTFOUND'])
 page=browser.new_page(viewport={'width':w.WIDTH,'height':w.HEIGHT},java_script_enabled=False)
 page.route('**/*',lambda route: route.abort())
 for style,widths,side_modes in [('double',range(1,11),('', '-top','-right','-bottom','-left')),('groove',range(2,11),('',)),('ridge',range(2,11),('',)),('inset',(2,7),('',)),('outset',(2,7),('',))]:
  for width in widths:
   for side in side_modes:
    value=f'{width}px {style} '+('rgb(228,12,91)' if style=='double' else 'currentcolor')
    css=f'body{{margin:0}}div{{width:40px;height:24px;background:rgb(20,60,100);color:lime;border{side}:{value}}}'
    raw=f'<!doctype html><style>{css}</style><div></div>'.encode()
    page.set_content(raw.decode())
    stock=Image.open(io.BytesIO(page.screenshot())).convert('RGB')
    png=w.zig_pixels(a.native.resolve(),Path('/usr/bin/inkscape'),raw,Path(tmp),'f',native_args=profile)
    if isinstance(png,dict):
     rows.append(dict(status='refused',detail=png,style=style,width=width,side=side));continue
    native=Image.frombytes('RGB',(w.WIDTH,w.HEIGHT),png[0])
    outset=lambda p: width if not side or side=='-'+p else 0
    x,y=40+outset('left')+outset('right'),24+outset('top')+outset('bottom')
    axes=[[(x//2,k) for k in range(y)],[(k,y//2) for k in range(x)]]
    checks=sum(native.getpixel(p)==stock.getpixel(p) for line in axes for p in line)
    total=sum(map(len,axes))
    rows.append(dict(status='pass' if checks==total else 'mismatch',style=style,width=width,side=side,source_sha256=sha(raw),native_sha256=sha(native.tobytes()),chromium_sha256=sha(stock.tobytes()),centerline_agreement=checks,centerline_total=total,whole_rgb_equal=native.tobytes()==stock.tobytes()))
 browser.close()
summary=dict(native_sha256=sha(a.native.read_bytes()),chromium_sha256=guard.CHROME_SHA,witnesses=len(rows),centerline_pass=sum(x['status']=='pass' for x in rows),whole_rgb_pass=sum(x.get('whole_rgb_equal',False) for x in rows),cases=rows)
a.output.write_text(json.dumps(summary,sort_keys=True,indent=2)+'\n')
print({k:v for k,v in summary.items() if k!='cases'})
