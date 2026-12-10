#!/usr/bin/env python3
"""Observe the responsive table's actual overflow in the exact archived page."""
import argparse
import importlib.util
import json
from pathlib import Path

p=argparse.ArgumentParser(description=__doc__)
for name in ('archive','dashboard-tool','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
p.add_argument('--width',type=int,default=1280)
a=p.parse_args()
assert 320 <= a.width <= 1280
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
css=b'.table-responsive{overflow-x:auto;-webkit-overflow-scrolling:touch}'
pair.VIEW=(a.width,800)
pins={k:(a.archive/v[0]).read_bytes() for k,v in pair.ASSETS.items()}
assert all(pair.sha(pins[k])==v[2] for k,v in pair.ASSETS.items())
raw=pins['/docs/5.3/dist/css/bootstrap.min.css']
assert raw.count(css)==1
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
js="""() => {
  const matches = [...document.querySelectorAll('.table-responsive')];
  return {
    viewport:[innerWidth,innerHeight],
    stockSupports:{
      overflowX:CSS.supports('overflow-x','auto'),
      webkitScrolling:CSS.supports('-webkit-overflow-scrolling','touch')
    },
    boxes:matches.map(el=>{
      const s=getComputedStyle(el), r=el.getBoundingClientRect(), table=el.querySelector('table');
      const t=table.getBoundingClientRect();
      return {
         display:s.display, overflowX:s.overflowX, overflowY:s.overflowY,
         webkitScrolling:s.getPropertyValue('-webkit-overflow-scrolling'),
         bounds:[r.left,r.top,r.width,r.height],
         tableBounds:[t.left,t.top,t.width,t.height],
         client:[el.clientWidth,el.clientHeight],
         scroll:[el.scrollWidth,el.scrollHeight],
         scrollOffset:[el.scrollLeft,el.scrollTop]
      };
    })
  };
}"""
_,r=pair.chromium(chrome,pins,lambda page:page.evaluate(js))
if a.width==1280: assert r['png_sha256']==pair.BASELINE_REFERENCE_SHA
r['raw_offset']=raw.index(css)
r['raw_rule_sha256']=pair.sha(css)
r['url']=pair.ORIGIN+pair.DOC
r['stylesheet_sha256']=pair.sha(raw)
print(json.dumps(r,indent=2))
