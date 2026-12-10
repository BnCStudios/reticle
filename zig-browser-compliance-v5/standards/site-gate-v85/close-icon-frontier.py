#!/usr/bin/env python3
"""Measure the genuine Bootstrap close-icon background in offline Chromium."""
import argparse,importlib.util,json,hashlib,re,urllib.parse
from io import BytesIO
from pathlib import Path
from PIL import Image,ImageChops
p=argparse.ArgumentParser(description=__doc__)
for n in ('archive','dashboard-tool','chromium'):
    p.add_argument('--'+n,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec);spec.loader.exec_module(pair)
pins={k:(a.archive/v[0]).read_bytes() for k,v in pair.ASSETS.items()}
assert all(pair.sha(pins[k])==v[2] for k,v in pair.ASSETS.items())
raw=pins['/docs/5.3/dist/css/bootstrap.min.css']
prefix=b'.btn-close{--bs-btn-close-color:#000;--bs-btn-close-bg:url('
assert raw.count(prefix)==1
off=raw.index(prefix);css=raw[off:raw.index(b'}',off)+1]
url=re.search(rb'--bs-btn-close-bg:url\("data:image/svg\+xml,([^"]+)"\)',css).group(1)
svg=urllib.parse.unquote_to_bytes(url.decode('ascii'))
from xml.etree import ElementTree as ET
doc=ET.fromstring(svg)
assert doc.tag=='{http://www.w3.org/2000/svg}svg' and [x.tag for x in doc]==['{http://www.w3.org/2000/svg}path']
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA

read="""() => [...document.querySelectorAll('.btn-close')].map(el=>{
  const r=el.getBoundingClientRect(),s=getComputedStyle(el);
  const ancestors=[];
  for(let x=el.parentElement;x;x=x.parentElement){
    let c=getComputedStyle(x);
    if(c.visibility!=='visible'||c.display==='none'||c.transform!=='none') ancestors.push({
      cls:x.className,display:c.display,visibility:c.visibility,transform:c.transform
    });
  }
  return {
    label:el.getAttribute('aria-label'),
    pointer:s.pointerEvents,visibility:s.visibility,bgIsSvg:s.backgroundImage.startsWith('url("data:image/svg+xml,'),
    bgSize:s.backgroundSize,bgPos:s.backgroundPosition,bgRepeat:s.backgroundRepeat,
    opacity:s.opacity,filter:s.filter,filterVar:s.getPropertyValue("--bs-btn-close-filter").trim(),rect:[r.x,r.y,r.width,r.height],rectCount:el.getClientRects().length,
    effectAncestors:ancestors
  };
})"""
setstyle="css=>{let s=document.getElementById('close-probe'); if(!s){ s=document.createElement('style');s.id='close-probe';document.head.append(s);}s.textContent=css;}"
reveal='.offcanvas-header{display:flex!important}.offcanvas-md{visibility:visible!important;transform:none!important}.btn-close{visibility:visible!important}'
def observe(page):
    original=page.screenshot()
    default=page.evaluate(read)
    page.evaluate(setstyle,reveal)
    page.wait_for_timeout(350)
    revealed=page.evaluate(read)
    painted=page.screenshot()
    page.evaluate(setstyle,reveal+'.btn-close{background-image:none!important}')
    page.wait_for_timeout(350)
    blank=page.screenshot()
    diff=ImageChops.difference(Image.open(BytesIO(painted)).convert('RGB'),Image.open(BytesIO(blank)).convert('RGB'))
    raw=diff.tobytes()
    pixels=sum(bool(any(raw[i:i+3])) for i in range(0,len(raw),3))
    page.evaluate(setstyle,reveal)
    page.evaluate("() => document.querySelector('.btn-close').classList.add('btn-close-white')")
    page.wait_for_timeout(350)
    white=page.evaluate(read)
    white_pixels=page.screenshot()
    changed=ImageChops.difference(Image.open(BytesIO(painted)).convert('RGB'),Image.open(BytesIO(white_pixels)).convert('RGB'))
    wraw=changed.tobytes()
    white_count=sum(bool(any(wraw[i:i+3])) for i in range(0,len(wraw),3))
    page.evaluate("() => { const x=document.querySelector('.btn-close'); x.classList.remove('btn-close-white'); x.dataset.bsTheme='dark' }")
    dark=page.evaluate(read)
    return dict(original_png_sha256=pair.sha(original),baseline=default,diagnostic_visible=revealed,
                diagnostic_white_class=white,diagnostic_dark_attribute=dark,
                filter_different_rgb_pixels=white_count,filter_diff_bounds=changed.getbbox(),
                removal_different_rgb_pixels=pixels,removal_diff_bounds=diff.getbbox())
res={}
for width,png in [(1280,pair.BASELINE_REFERENCE_SHA),(390,"28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3")]:
    pair.VIEW=(width,800)
    _,r=pair.chromium(chrome,pins,observe)
    assert r['observations']['original_png_sha256']==png
    assert r['observations']['removal_different_rgb_pixels']>0
    assert r['observations']['filter_different_rgb_pixels']>0
    r.pop('png_sha256') # pair captures after diagnostic overlay; not a real preview.
    res[str(width)]=r
print(json.dumps(dict(schema=1,scope='Pinned Chromium unchanged measurements and separate local style-only diagnostic. No native or WPT claim.',
    url=pair.ORIGIN+pair.DOC,raw_rule_offset=off,raw_rule_sha256=pair.sha(css),
    inline_svg_sha256=hashlib.sha256(svg).hexdigest(),svg_element_counts={'svg':1,'path':1},
    svg_viewbox=doc.attrib['viewBox'],results=res),indent=2))
