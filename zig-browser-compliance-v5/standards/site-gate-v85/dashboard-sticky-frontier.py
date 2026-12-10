#!/usr/bin/env python3
"""Read the real sticky header and contrast a local relative-only diagnostic."""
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
rule=b'.sticky-top{position:-webkit-sticky;position:sticky;top:0;z-index:1020}'
assert raw.count(rule)==1
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
js="""() => ({
    window:[innerWidth,innerHeight], scrollY, scrollHeight:document.documentElement.scrollHeight,
    supports:{webkit:CSS.supports('position','-webkit-sticky'),standard:CSS.supports('position','sticky')},
    hosts:[...document.querySelectorAll('.sticky-top')].map(e=>{
      const r=e.getBoundingClientRect(),s=getComputedStyle(e);
      return {tag:e.localName,position:s.position,zIndex:s.zIndex,top:s.top,rect:[r.x,r.y,r.width,r.height]};
    })
})"""
style="css=>{let s=document.getElementById('sticky-probe'); if(!s){s=document.createElement('style');s.id='sticky-probe';document.head.append(s)} s.textContent=css}"
def observe(page):
    baseline=page.screenshot()
    before=page.evaluate(js)
    page.evaluate(style,'.sticky-top{position:relative!important}')
    relative=page.screenshot()
    relative_first=page.evaluate(js)
    page.evaluate(style,'')
    page.evaluate("() => scrollTo(0,64)")
    page.wait_for_timeout(250)
    sticky_scrolled=page.evaluate(js)
    page.evaluate(style,'.sticky-top{position:relative!important}')
    relative_scrolled=page.evaluate(js)
    return dict(original_png_sha256=pair.sha(baseline),
       relative_first_png_sha256=pair.sha(relative),
       before=before,relative_first=relative_first,
       sticky_scrolled=sticky_scrolled,relative_scrolled=relative_scrolled)
profiles=[((1280,800),pair.BASELINE_REFERENCE_SHA),((390,800),"28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3"),
          ((1280,500),None)]
out={}
for (w,h),pin in profiles:
    pair.VIEW=(w,h)
    _,r=pair.chromium(chrome,pins,observe)
    if pin is not None: assert r['observations']['original_png_sha256']==pin
    r.pop('png_sha256')
    out[f'{w}x{h}']=r
print(json.dumps(dict(schema=1,url=pair.ORIGIN+pair.DOC,raw_offset=raw.index(rule),rule_sha256=pair.sha(rule),
    scope='Exact offline page bytes, unchanged first shots before controlled style switch. 1280x500 is a newly measured diagnostic viewport, not original ten. No native claim.',profiles=out),indent=2))
