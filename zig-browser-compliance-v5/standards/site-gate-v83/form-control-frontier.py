#!/usr/bin/env python3
"""Read actual script-off form control visibility from pinned Chromium."""
import argparse, importlib.util, json
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
for name in ('archive','dashboard-tool','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
pins={k:(a.archive/v[0]).read_bytes() for k,v in pair.ASSETS.items()}
assert all(pair.sha(pins[k])==v[2] for k,v in pair.ASSETS.items())
raw=pins['/docs/5.3/dist/css/bootstrap.min.css']
rule_head=b'.form-control{display:block;width:100%;padding:.375rem .75rem;'
assert raw.count(rule_head)==1
offset=raw.index(rule_head)
cap=raw[offset:raw.index(b'}',offset)+1]
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
js="""() => {
  const hiddenAncestor=el=>{
    for(let e=el.parentElement; e; e=e.parentElement) {
      if(getComputedStyle(e).display==='none') return {tag:e.localName,id:e.id,classes:e.className};
    }
    return null;
  };
  const matches=[...document.querySelectorAll('.form-control')];
  return {viewport:[innerWidth,innerHeight],
    matches:matches.map(el=>{
      const s=getComputedStyle(el), r=el.getBoundingClientRect();
      return {tag:el.localName,type:el.type,display:s.display,ancestor:hiddenAncestor(el),
        rect:[r.left,r.top,r.width,r.height],appearance:s.appearance,backgroundClip:s.backgroundClip,
        transitions:[s.transitionProperty,s.transitionDuration,s.transitionTimingFunction],
        rectCount:el.getClientRects().length};
    })
  };
}"""
results={}
for width in [1280,390]:
    pair.VIEW=(width,800)
    _,r=pair.chromium(chrome,pins,lambda page:page.evaluate(js))
    if width==1280: assert r['png_sha256']==pair.BASELINE_REFERENCE_SHA
    results[str(width)]=r
print(json.dumps(dict(raw_offset=offset,raw_rule_sha256=pair.sha(cap),measurements=results),indent=2))
