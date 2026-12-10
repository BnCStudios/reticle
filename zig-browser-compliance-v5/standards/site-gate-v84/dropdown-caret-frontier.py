#!/usr/bin/env python3
"""Measure actual CSS-generated caret pixels on the exact offline Dashboard."""
import argparse,importlib.util,json
from io import BytesIO
from pathlib import Path
from PIL import Image,ImageChops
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
rawhead=b'.dropdown-toggle::after{display:inline-block;margin-left:.255em;vertical-align:.255em;content:"";'
assert raw.count(b'}'+rawhead)==1
start=raw.index(b'}'+rawhead)+1; rule=raw[start:raw.index(b'}',start)+1]
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA

script=r"""() => [...document.querySelectorAll('.dropdown-toggle')].map(el=>{
  const r=el.getBoundingClientRect(),s=getComputedStyle(el,"::after");
  return {
    tag:el.localName,id:el.id,classes:el.className,
    label:(el.getAttribute('aria-label')||el.innerText||'').trim().replace(/\s+/g,' ').slice(0,70),
    rect:[r.left,r.top,r.width,r.height],
    isBox:el.getClientRects().length>0,
    after:{content:s.content,display:s.display,fontSize:s.fontSize,
       margins:[s.marginLeft,s.marginRight],verticalAlign:s.verticalAlign,
       width:s.width,height:s.height,
       borderWidths:[s.borderTopWidth,s.borderRightWidth,s.borderBottomWidth,s.borderLeftWidth],
       borderColors:[s.borderTopColor,s.borderRightColor,s.borderBottomColor,s.borderLeftColor]
      }
  };
})"""
def rgb(data):
    return Image.open(BytesIO(data)).convert('RGB')
def observe(page):
    before=page.screenshot()
    hosts=page.evaluate(script)
    page.evaluate("css => { const s=document.createElement('style'); s.id='offline-caret-diagnostic'; s.textContent=css; document.head.append(s); }", '.dropdown-toggle::after{visibility:hidden!important}')
    page.wait_for_timeout(350)
    hidden=page.screenshot()
    paint_diff=ImageChops.difference(rgb(before),rgb(hidden))
    paint_bytes=paint_diff.tobytes()
    paint_pixels=sum(bool(any(paint_bytes[i:i+3])) for i in range(0,len(paint_bytes),3))
    assert paint_pixels>0
    page.evaluate("css => { document.querySelector('#offline-caret-diagnostic').textContent=css; }", '.dropdown-toggle::after{content:none!important}')
    page.wait_for_timeout(350)
    after=page.screenshot()
    diff=ImageChops.difference(rgb(before),rgb(after))
    bits=diff.tobytes()
    width=diff.width
    # Report actual changed pixels including any induced host layout differences.
    clusters={}
    for i in range(0,len(bits),3):
        if not any(bits[i:i+3]):
            continue
        x=(i//3)%width; y=(i//3)//width
        for h in hosts:
            left,top,w,ht=h['rect']
            if h['isBox'] and left-2<=x<=left+w+2 and top-2<=y<=top+ht+2:
                clusters[h['label']]=clusters.get(h['label'],0)+1
                break
        else:
            clusters['[outside original dropdown bounds]']=clusters.get('[outside original dropdown bounds]',0)+1
    return dict(exact_original_png_sha256=pair.sha(before),
                control_png_sha256=pair.sha(after),selectors=hosts,
                paint_only=dict(hidden_png_sha256=pair.sha(hidden),different_pixel_count=paint_pixels,
                                difference_rectangle=paint_diff.getbbox()),
                different_pixel_count=sum(clusters.values()),by_original_control=clusters,
                difference_rectangle=diff.getbbox())
data={}
for width,digest in [(1280,pair.BASELINE_REFERENCE_SHA),(390,"28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3")]:
    pair.VIEW=(width,800)
    _,r=pair.chromium(chrome,pins,observe)
    assert r['observations']['exact_original_png_sha256']==digest
    r['viewport']=[width,800]
    assert r['observations']['different_pixel_count']>0
    data[str(width)]=r
print(json.dumps(dict(schema=1,raw_rule_start=start,raw_rule_sha256=pair.sha(rule),
    change='Measured Chromium-only diagnostic: compare unmodified reference to overlays hiding paint only, and removing generated dropdown-toggle ::after content. No page JavaScript or network.',
    measurements=data),indent=2))
