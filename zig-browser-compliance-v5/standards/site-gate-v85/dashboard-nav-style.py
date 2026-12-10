#!/usr/bin/env python3
"""Measure archive navigation styles on verifiably exact offline Chromium inputs."""
import argparse,importlib.util,json
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
for name in ('archive','dashboard-tool','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec);spec.loader.exec_module(pair)
pins={k:(a.archive/v[0]).read_bytes() for k,v in pair.ASSETS.items()}
assert all(pair.sha(pins[k])==v[2] for k,v in pair.ASSETS.items())
raw=pins['/docs/5.3/dist/css/bootstrap.min.css']
heads=[b'.nav{--bs-nav-link-padding-x:1rem;',b'.nav-link{display:block;padding:var(--bs-nav-link-padding-y) var(--bs-nav-link-padding-x);']
rules={}
for name,head in zip(['.nav','.nav-link'],heads):
    assert raw.count(head)==1
    i=raw.index(head)
    rule=raw[i:raw.index(b'}',i)+1]
    rules[name]={'source_offset':i,'sha256':pair.sha(rule)}
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA

script="""() => {
  const state=els=>els.map(e=>{
    let style=getComputedStyle(e);
    let navWeight=style.getPropertyValue('--bs-nav-link-font-weight');
    return {
      role:e.localName,classes:e.className,tagColor:style.color,
      display:style.display,background:style.backgroundColor,backgroundImage:style.backgroundImage,
      listStyle:style.listStyleType, fontSize:style.fontSize,fontWeight:style.fontWeight,
      navWeight, navWeightHasToken:!!navWeight.trim(),
      visibleBox:e.getClientRects().length>0
    };
  });
  return {
    viewport:[innerWidth,innerHeight],
    nav:state([...document.querySelectorAll('.nav')]),
    navLinks:state([...document.querySelectorAll('.nav-link')])
  };
}"""
results={}
for width,png in [(1280,pair.BASELINE_REFERENCE_SHA),(390,"28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3")]:
    pair.VIEW=(width,800)
    _,r=pair.chromium(chrome,pins,lambda page:page.evaluate(script))
    assert r['png_sha256']==png
    results[str(width)]=r
print(json.dumps(dict(schema=1,scope='Original pinned navigation styles, scripts off, no native credit.',rules=rules,results=results),indent=2))
