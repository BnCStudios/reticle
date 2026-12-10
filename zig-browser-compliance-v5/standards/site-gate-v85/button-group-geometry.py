#!/usr/bin/env python3
"""Verify visible normal-state Bootstrap button adjacency on exact archive."""
import argparse
import importlib.util
import json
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
expected_prefixes=[
    '.btn-group>.btn-group:not(:first-child),.btn-group>:not(.btn-check:first-child)+.btn',
    '.btn-group>.btn-group:not(:last-child)>.btn,.btn-group>.btn.dropdown-toggle-split:first-child,.btn-group>.btn:not(:last-child):not(.dropdown-toggle)',
    '.btn-group>.btn-group:not(:first-child)>.btn,.btn-group>.btn:nth-child(n+3),.btn-group>:not(.btn-check)+.btn'
]
parts=[]
for selector in expected_prefixes:
    head=selector.encode()+b'{'
    assert raw.count(head)==1
    start=raw.index(head)
    data=raw[start:raw.index(b'}',start)+1]
    parts.append(dict(selector=selector,offset=start,sha256=pair.sha(data),
                      declarations=data[len(head):-1].decode()))
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
script="""selectors => {
  const names = sel=>[...document.querySelectorAll(sel)].map(e=>e.innerText.trim());
  const rect=e=>{const r=e.getBoundingClientRect();return [r.left,r.top,r.width,r.height].map(n=>Math.round(n*64));};
  return {
    viewport:[innerWidth,innerHeight],
    matches:Object.fromEntries(selectors.map(s=>[s,names(s)])),
    groups:[...document.querySelectorAll('.btn-group')].map(g=>({
      rectPx64:rect(g),
      buttons:[...g.querySelectorAll(':scope > .btn')].map(e=>{
        let s=getComputedStyle(e);
        return {text:e.innerText.trim(),rectPx64:rect(e),marginLeft:s.marginLeft,
                  borderLeftWidth:s.borderLeftWidth,borderRightWidth:s.borderRightWidth,
                  corners:[s.borderTopLeftRadius,s.borderTopRightRadius,s.borderBottomRightRadius,s.borderBottomLeftRadius]};
      })
    }))
  };
}"""
results={}
for width,png in [(1280,pair.BASELINE_REFERENCE_SHA),(390,"28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3")]:
    pair.VIEW=(width,800)
    _,r=pair.chromium(chrome,pins,lambda page:page.evaluate(script,[s for p in expected_prefixes for s in p.split(',')]))
    assert r['png_sha256']==png
    groups=r['observations']['groups']
    assert len(groups)==1
    first,second=groups[0]['buttons']
    assert second['rectPx64'][0]-(first['rectPx64'][0]+first['rectPx64'][2])==-64
    assert first['corners']==['4px','0px','0px','4px']
    assert second['corners']==['0px','4px','4px','0px']
    results[str(width)]=r
print(json.dumps(dict(schema=1,scope='Pinned Chromium scripts-off original archive; selector applicability and computed geometry only.',url=pair.ORIGIN+pair.DOC,rules=parts,results=results),indent=2))
