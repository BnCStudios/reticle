#!/usr/bin/env python3
"""Test the actual joint bootstrap selector's initial and pressed state on local archive."""
import argparse,importlib.util,json
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
for name in ('archive','dashboard-tool','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec); spec.loader.exec_module(pair)
pins={k:(a.archive/v[0]).read_bytes() for k,v in pair.ASSETS.items()}
assert all(pair.sha(pins[k])==v[2] for k,v in pair.ASSETS.items())
raw=pins['/docs/5.3/dist/css/bootstrap.min.css']
head=b'.btn-group-vertical>.btn-check:checked+.btn,.btn-group-vertical>.btn-check:focus+.btn,'
assert raw.count(head)==1
start=raw.index(head); opening=raw.index(b'{',start)
rule=raw[start:raw.index(b'}',opening)+1]
selector=raw[start:opening].decode()
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
js="""selector=>{
  let arms=selector.split(',');
  let q=s=>document.querySelectorAll(s).length;
  let b=[...document.querySelectorAll('.btn-group>.btn')].map(e=>[e.innerText.trim(),getComputedStyle(e).zIndex]);
  return {counts:Object.fromEntries(arms.map(arm=>[arm,q(arm)])),zIndexes:b};
}"""
def observe(page):
    original=page.screenshot()
    before=page.evaluate(js,selector)
    b=page.locator('.btn-group>.btn').first.bounding_box()
    assert b
    x,y=b['x']+b['width']/2,b['y']+b['height']/2
    page.mouse.move(x,y)
    hover=page.evaluate(js,selector)
    page.mouse.down()
    press=page.evaluate(js,selector)
    # Do not release over button: no click or external navigation.
    return dict(original_png_sha256=pair.sha(original),before=before,hover=hover,press=press)
res={}
for w,png in [(1280,pair.BASELINE_REFERENCE_SHA),(390,"28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3")]:
    pair.VIEW=(w,800)
    _,r=pair.chromium(chrome,pins,observe)
    assert r['observations']['original_png_sha256']==png
    assert sum(r['observations']['before']['counts'].values())==0
    assert r['observations']['hover']['counts']['.btn-group>.btn:hover']==1
    assert r['observations']['press']['counts']['.btn-group>.btn:active']==1
    res[str(w)]=r
print(json.dumps(dict(schema=1,rule_offset=start,rule_sha256=pair.sha(rule),selector=selector,observations=res),indent=2))
