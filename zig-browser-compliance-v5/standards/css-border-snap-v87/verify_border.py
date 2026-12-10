#!/usr/bin/env python3
"""Stock scale-one device snapping on real native computed border paint."""
import argparse,hashlib,io,json,subprocess
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright
PIN='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
VIEW=(180,120)
def sha(b):return hashlib.sha256(b).hexdigest()
def bits(b):return Image.open(io.BytesIO(b)).convert('RGB').tobytes()
p=argparse.ArgumentParser(description=__doc__)
for k in ('renderer','chromium','output'):p.add_argument('--'+k,required=True,type=lambda s:Path(s).resolve())
a=p.parse_args()
assert sha(a.chromium.read_bytes())==PIN
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=['--disable-background-networking','--disable-sync'])
    c=b.new_context(viewport=dict(zip(('width','height'),VIEW)),device_scale_factor=1,offline=True,java_script_enabled=False,service_workers='block')
    page,svg=c.new_page(),c.new_page()
    rows=[]
    for value, expected in [('0',0),('.025em',1),('.060em',1),('.065em',1),('.1rem',1),('.19em',3),('.3em',4),('.625em',10),('.7em',11)]:
        src='<!doctype html><body style="margin:0"><div style="width:70px;height:35px;background:#7a9;border:'+value+' solid #e32"></div></body>'
        page.set_content(src)
        want=bits(page.screenshot())
        css,rect=page.locator('div').evaluate("""e=>{const s=getComputedStyle(e),r=e.getBoundingClientRect();return [[s.borderTopWidth,s.borderRightWidth,s.borderBottomWidth,s.borderLeftWidth],[r.x,r.y,r.width,r.height]];}""")
        assert css==[str(expected)+'px']*4 and rect==[0,0,70+2*expected,35+2*expected],(value,css,rect)
        got=subprocess.run([str(a.renderer),'snapshot','--certify-static','--standards-body-flow','--fixed-first-frame','--viewport',*map(str,VIEW)],
                           input=src.encode(),capture_output=True,timeout=15)
        assert not got.returncode,(value,got.stderr.decode())
        doc=json.loads(got.stdout)
        assert not doc['actions']
        svg.set_content('<style>body{margin:0}</style>'+doc['svg'])
        rgb=bits(svg.screenshot())
        rows.append({'length':value,'width':expected,'rect':rect,'source':sha(src.encode()),'chromium_rgb':sha(want),'native_rgb':sha(rgb),'exact':rgb==want})
    c.close(); b.close()
a.output.write_text(json.dumps({'chromium':PIN,'native':sha(a.renderer.read_bytes()),'rows':rows},indent=2)+'\n')
assert all(r['exact'] for r in rows), rows
print('Exact computed widths and RGB:',len(rows))
