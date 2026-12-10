"""Run scripts-off Chromium controls at pinned binary, with no network."""
import argparse,json
from hashlib import sha256
from io import BytesIO
from pathlib import Path
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright
p = argparse.ArgumentParser()
for n in ('chromium','archive','rule','out'):
    p.add_argument('--'+n, required=True, type=Path)
a=p.parse_args()
digest=lambda b: sha256(b).hexdigest()
pin='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert digest(a.chromium.read_bytes())==pin
entry=json.loads(a.rule.read_text())
source=a.archive.read_bytes()
byte=entry['raw_offset']
rule=entry['rule']
assert digest(source)==entry['sha256'] and source[byte:byte+len(rule)]==rule.encode()
harness_css='''body{margin:12px;background:#aef;font-family:sans-serif}
.fixture{width:190px;--bs-body-color:#000;--bs-body-bg:#fde646;
--bs-border-width:7px;--bs-border-color:transparent;--bs-border-radius:2px}
.check{display:block;width:24px;height:24px;margin-top:12px}'''
harness_html='<div class=fixture><input class="form-control w-100 rounded-0 border-0" type=text placeholder=Search aria-label=Search><input type=checkbox class=check checked></div>'
variants={
  'exact': (rule, '-webkit-appearance:none'),
  'omit_gecko': (rule.replace('-moz-appearance:none;', ''), '-webkit-appearance:none'),
  'change_real_clip': (rule.replace('background-clip:padding-box', 'background-clip:border-box'), '-webkit-appearance:none'),
  'remove_real_alias': (rule, '-moz-appearance:none'),
}
computed={}
images={}
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    context=browser.new_context(viewport={'width':260,'height':125}, device_scale_factor=1,offline=True,java_script_enabled=False,service_workers='block')
    context.route('**/*',lambda route:route.abort())
    page=context.new_page()
    for name,(css,check) in variants.items():
        html='<!doctype html><style>'+harness_css+css+'.check{'+check+'}</style>'+harness_html
        page.set_content(html)
        computed[name]=page.evaluate('''()=>({
          controls:[...document.querySelectorAll('input')].map(n=>{
            const g=getComputedStyle(n), r=n.getBoundingClientRect();
            return {rect:[r.x,r.y,r.width,r.height],appearance:g.appearance,
              alias:g.getPropertyValue('-webkit-appearance'),
              gecko:g.getPropertyValue('-moz-appearance'),clip:g.backgroundClip};
          }),
          supports:['appearance','-webkit-appearance','-moz-appearance','background-clip']
            .map(n=>CSS.supports(n,n==='background-clip'?'padding-box':'none'))
        })''')
        images[name]=Image.open(BytesIO(page.screenshot())).convert('RGB')
    browser.close()
assert computed['exact']==computed['omit_gecko']
assert computed['exact']['supports']==[True,True,False,True]
assert computed['exact']['controls'][0]['clip']=='padding-box'
assert computed['change_real_clip']['controls'][0]['clip']=='border-box'
assert computed['exact']['controls'][1]['appearance']=='none'
assert computed['remove_real_alias']['controls'][1]['appearance']=='auto'
rows={}
ref=images['exact']
for name,im in images.items():
    pixel_delta=sum(1 for px in ImageChops.difference(ref,im).getdata() if any(px))
    rows[name]={'computed':computed[name],'rgb_sha256':digest(im.tobytes()),'pixel_delta':pixel_delta}
assert rows['omit_gecko']['pixel_delta']==0
assert rows['change_real_clip']['pixel_delta']>0
assert rows['remove_real_alias']['pixel_delta']>0
a.out.write_text(json.dumps({'chromium_sha256':pin,'exact_selector':entry,'results':rows,
    'scope':'Archived declaration with authored form and real alias/clip holdouts, not native or whole Dashboard parity.'},indent=2)+'\n')
