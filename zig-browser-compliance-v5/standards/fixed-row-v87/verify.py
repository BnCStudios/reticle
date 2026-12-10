#!/usr/bin/env python3
"""Detached Zig intrinsic row geometry versus native Chromium layout."""
import argparse,hashlib,json,subprocess
from itertools import product
from pathlib import Path
from playwright.sync_api import sync_playwright
PIN='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
def h(raw):return hashlib.sha256(raw).hexdigest()
p=argparse.ArgumentParser(description=__doc__)
for key in ('chromium','native','out'): p.add_argument('--'+key,type=lambda x:Path(x).resolve(),required=True)
a=p.parse_args()
assert h(a.chromium.read_bytes())==PIN
rows=[]
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=['--disable-background-networking','--disable-sync'])
    context=b.new_context(offline=True,java_script_enabled=False,service_workers='block',device_scale_factor=1)
    page=context.new_page()
    for (W,H), (svgw,svgh), (before,after), leading, border in product(
        [(1280,800),(390,260)],[(16,16),(23,11)],[(4,4),(7,1)],[.0625,1.9,4.08,7.25],[.4,4.8]):
        page.set_viewport_size({'width':W,'height':H})
        html=f'''<!doctype html><style>
        body{{margin:0;font:16px sans-serif}}
        section{{position:fixed;bottom:0;right:0;margin:0 16px 16px 0}}
        div{{display:flex;align-items:center;padding:8px 12px;border:1px solid transparent}}
        svg{{display:block;width:{svgw}px;height:{svgh}px;margin:{before}px 0 {after}px}}
        i{{margin-left:{leading}px;border-top:{border}px solid white;border-left:{border}px solid transparent;border-right:{border}px solid transparent}}
        </style><section id=host><div><svg id=icon viewBox="0 0 10 10"><path d="M0 0h10v10z"/></svg><i id=caret></i></div></section>'''
        page.set_content(html)
        want=page.evaluate("""() => ['host','icon','caret'].map(id=>{const r=document.getElementById(id).getBoundingClientRect();return [r.x,r.y,r.width,r.height].map(x=>Math.round(x*64));})""")
        got=json.loads(subprocess.check_output([str(a.native),*map(str,[W,H,16,16,13,13,9,9,svgw,svgh,before,after,border,leading])], timeout=3))
        rows.append({'viewport':[W,H],'icon':[svgw,svgh,before,after],'widths':[border,leading],
                     'fixture_sha256':h(html.encode()),'chromium':want,'zig':got,'exact':want==got})
    context.close(); b.close()
a.out.write_text(json.dumps({'scope':'Detached primitive geometry. No Dashboard frame or production admission claimed.',
    'chromium_sha256':PIN,'native_sha256':h(a.native.read_bytes()),'rows':rows},indent=2,sort_keys=True)+'\n')
fail=[i for i,r in enumerate(rows) if not r['exact']]
print('Exact',len(rows)-len(fail),'/',len(rows), 'mismatch rows:',fail)
assert not fail
