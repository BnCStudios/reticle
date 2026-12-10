#!/usr/bin/env python3
"""Read whether Bootstrap's authored inline-flex is blockified in real archive."""
import argparse,importlib.util,json
from pathlib import Path
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(description=__doc__)
for name in ('archive','dashboard-tool','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec); spec.loader.exec_module(pair)
pins={k:(a.archive/v[0]).read_bytes() for k,v in pair.ASSETS.items()}
assert all(pair.sha(pins[k])==v[2] for k,v in pair.ASSETS.items())
raw=pins['/docs/5.3/dist/css/bootstrap.min.css']
rule=b'.btn-group,.btn-group-vertical{position:relative;display:inline-flex;vertical-align:middle}'
assert raw.count(rule)==1
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
script="""() => [...document.querySelectorAll('.btn-group,.btn-group-vertical')].map(e=>{
  const r=e.getBoundingClientRect(),s=getComputedStyle(e),p=getComputedStyle(e.parentElement);
  return {tag:e.localName,classes:e.className,display:s.display,position:s.position,verticalAlign:s.verticalAlign,
     rect:[r.left,r.top,r.width,r.height],parentClasses:e.parentElement.className,parentDisplay:p.display,
     children:[...e.children].map(c=>[c.localName,c.getBoundingClientRect().width])
  };
})"""
results={}
for width,png in [(1280,pair.BASELINE_REFERENCE_SHA),(390,"28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3")]:
    pair.VIEW=(width,800)
    _,r=pair.chromium(chrome,pins,lambda page:page.evaluate(script))
    assert r['png_sha256']==png
    results[str(width)]=r
positive_html="""<!doctype html><style>
.btn-group {display:inline-flex; vertical-align:middle; width:40px;height:12px}
.flex {display:flex;}
</style>
<div>text <span id="inline" class="btn-group"></span> text</div>
<div class="flex"><span id="blockified" class="btn-group"></span></div>
"""
with sync_playwright() as pw:
    br=pw.chromium.launch(executable_path=str(chrome),chromium_sandbox=True)
    ctx=br.new_context(offline=True,java_script_enabled=False,service_workers='block',viewport={'width':320,'height':120})
    pg=ctx.new_page(); pg.set_content(positive_html)
    control=pg.evaluate("()=>['inline','blockified'].map(id=>[id,getComputedStyle(document.getElementById(id)).display])")
    br.close()
assert control==[['inline','inline-flex'],['blockified','flex']]
print(json.dumps(dict(schema=1,rule_offset=raw.index(rule),rule_sha256=pair.sha(rule),url=pair.ORIGIN+pair.DOC,
    real_archives=results,authored_control=control),indent=2))
