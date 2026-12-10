#!/usr/bin/env python3
"""Read current decoration applicability for the archived link-secondary rule."""
import argparse,importlib.util,json
from pathlib import Path
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(description=__doc__)
for name in ('archive','dashboard-tool','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec);spec.loader.exec_module(pair)
pins={k:(a.archive/v[0]).read_bytes() for k,v in pair.ASSETS.items()}
assert all(pair.sha(pins[k])==v[2] for k,v in pair.ASSETS.items())
raw=pins['/docs/5.3/dist/css/bootstrap.min.css']
prefix=b'.link-secondary{color:RGBA(var(--bs-secondary-rgb),var(--bs-link-opacity,1))'
assert raw.count(prefix)==1
off=raw.index(prefix);css=raw[off:raw.index(b'}',off)+1]
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
script=r"""() => [...document.querySelectorAll('.link-secondary')].map(e=>{
   let r=e.getBoundingClientRect(),s=getComputedStyle(e);
   return {name:(e.getAttribute('aria-label')||e.innerText).trim().replace(/\s+/g,' '),
      color:s.color,decorationLine:s.textDecorationLine,decorationColor:s.textDecorationColor,
      drawBox:r.width>0&&r.height>0&&r.top<innerHeight&&r.right>0&&r.left<innerWidth&&r.bottom>0&&s.visibility==='visible'};
})"""
results={}
for width,png in [(1280,pair.BASELINE_REFERENCE_SHA),(390,"28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3")]:
    pair.VIEW=(width,800)
    _,r=pair.chromium(chrome,pins,lambda page:page.evaluate(script))
    assert r['png_sha256']==png
    results[str(width)]=r
fixture='''<!doctype html><style>
div{color:red;font:20px sans-serif;text-decoration:underline}
#webkit{-webkit-text-decoration-color:rgb(0,128,0)}
#standard{text-decoration-color:rgb(0,128,0)}
#overridden{-webkit-text-decoration-color:red;text-decoration-color:rgb(0,128,0)}
</style><div id=none>None</div><div id=webkit>Alias</div><div id=standard>Standard</div><div id=overridden>Order</div>'''
with sync_playwright() as p:
    br=p.chromium.launch(executable_path=str(chrome),chromium_sandbox=True)
    ctx=br.new_context(offline=True,java_script_enabled=False,service_workers='block')
    pg=ctx.new_page();pg.set_content(fixture)
    witness=pg.evaluate("""() => [...document.querySelectorAll('div')].map(e=> {
      let s=getComputedStyle(e);
      return [e.id,s.color,s.textDecorationColor,s.getPropertyValue('-webkit-text-decoration-color')];
    })""")
    supported=pg.evaluate('()=>[CSS.supports("-webkit-text-decoration-color","red"),CSS.supports("text-decoration-color","red")]')
    br.close()
assert supported==[False,True]
assert all(row[1]=='rgb(255, 0, 0)' for row in witness)
assert all(row[3]=='' for row in witness)
assert [row[2] for row in witness]==['rgb(255, 0, 0)','rgb(255, 0, 0)','rgb(0, 128, 0)','rgb(0, 128, 0)']
print(json.dumps(dict(schema=1,url=pair.ORIGIN+pair.DOC,rule_offset=off,rule_sha256=pair.sha(css),
    exact_reference=results,prefixed_then_standard_supported=supported,authored_property_control=witness),indent=2))
