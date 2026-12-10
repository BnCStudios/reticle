#!/usr/bin/env python3
"""Test the exact shorthand reset and ordering in stock pinned Chromium."""
import argparse,hashlib,json
from pathlib import Path
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--chromium',type=Path,required=True)
a=p.parse_args()
chrome=a.chromium.resolve(strict=True)
sha=hashlib.sha256(chrome.read_bytes()).hexdigest()
assert sha=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
fixture='''<!doctype html><style>
#reset { background:linear-gradient(red,blue) 5px 5px/8px 8px no-repeat fixed content-box padding-box #eee; background: 0 0; }
#cascade { background: 0 0; background-color:green; }
#invalid { background-color:red; background: 0 0 0; }
#emptyVar { font-weight:600; --empty: ; }
#emptyVar > span {font-weight:200; font-weight:var(--empty);}
</style>
<div id=reset></div><div id=cascade></div><div id=invalid></div><div id=emptyVar><span></span></div>'''
with sync_playwright() as p:
    br=p.chromium.launch(executable_path=str(chrome),chromium_sandbox=True)
    ctx=br.new_context(offline=True,java_script_enabled=False,service_workers='block')
    page=ctx.new_page()
    page.set_content(fixture)
    r=page.evaluate('''()=> {
      const values=(name)=>{
        let s=getComputedStyle(document.getElementById(name));
        return {color:s.backgroundColor,image:s.backgroundImage,position:s.backgroundPosition,size:s.backgroundSize,repeat:s.backgroundRepeat,attachment:s.backgroundAttachment,origin:s.backgroundOrigin,clip:s.backgroundClip};
      };
      return {values:Object.fromEntries(['reset','cascade','invalid'].map(k=>[k,values(k)])),
             fontWeight:getComputedStyle(document.querySelector('#emptyVar span')).fontWeight,
             valid:CSS.supports('background','0 0'),invalid:CSS.supports('background','0 0 0')};
    }''')
    br.close()
assert r['values']['reset']==dict(color='rgba(0, 0, 0, 0)',image='none',position='0px 0px',size='auto',repeat='repeat',attachment='scroll',origin='padding-box',clip='border-box')
assert r['values']['cascade']['color']=='rgb(0, 128, 0)' and r['values']['invalid']['color']=='rgb(255, 0, 0)'
assert r['fontWeight']=='600' and r['valid'] and not r['invalid']
print(json.dumps(dict(schema=1,scope='Authored Chromium CSSOM witness, no native or conformance credit',chrome_sha256=sha,
    fixture_sha256=hashlib.sha256(fixture.encode()).hexdigest(),evidence=r),indent=2))
