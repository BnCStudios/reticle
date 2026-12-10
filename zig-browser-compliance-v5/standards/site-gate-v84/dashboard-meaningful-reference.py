#!/usr/bin/env python3
"""Read pinned scripts-off Dashboard regions and visible controls; no scoring claim."""
import argparse
import importlib.util
import json
from pathlib import Path
from io import BytesIO
from PIL import Image

p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--archive',type=Path,required=True)
p.add_argument('--dashboard-tool',type=Path,required=True)
p.add_argument('--chromium',type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('dash_pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
pins={url:(a.archive/data[0]).read_bytes() for url,data in pair.ASSETS.items()}
assert all(pair.sha(pins[url])==data[2] for url,data in pair.ASSETS.items())
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
script=r"""() => {
    const isVisible=e => {
      const r=e.getBoundingClientRect(), s=getComputedStyle(e);
      return r.width>0 && r.height>0 && r.right>0 && r.bottom>0 &&
        r.left<innerWidth && r.top<innerHeight &&
        s.visibility==='visible' && Number(s.opacity)>0;
    };
    const bounds=e=>{
      const r=e.getBoundingClientRect();
      return [r.left,r.top,r.width,r.height].map(x=>x*64);
    };
    const name=e=>(e.getAttribute('aria-label')||e.innerText||'').trim().replace(/\s+/g,' ').slice(0,72);
    const targets=[...document.querySelectorAll('a[href],button:not([disabled])')].filter(isVisible).map(e=>{
      const r=e.getBoundingClientRect();
      const x=Math.max(0,Math.min(innerWidth-1,Math.floor(r.left+r.width/2)));
      const y=Math.max(0,Math.min(innerHeight-1,Math.floor(r.top+r.height/2)));
      return {tag:e.localName, label:name(e), rect_px64:bounds(e),
        center:[x,y],sameCenterHit: e.contains(document.elementFromPoint(x,y))};
    });
    const group=(selector)=>[...document.querySelectorAll(selector)].filter(isVisible).map(e=>({
      tag:e.localName,label:name(e),rect_px64:bounds(e)
    }));
    const counts=(selector)=>[...document.querySelectorAll(selector)].filter(isVisible).length;
    return {
      viewport:[innerWidth,innerHeight],targets,
      heading:group('h1,h2'),
      main:group('main'),
      sidebar:group('.sidebar'),
      table:group('.table'),
      header:group('header.navbar'),
      allCanvas:document.querySelectorAll('canvas').length,
      visibleCanvas:counts('canvas'),
      visibleTableHeaders:counts('table th'),
      visibleDataCells:counts('table td')
    };
}"""
png, result=pair.chromium(chrome,pins,lambda page:page.evaluate(script))
assert result['png_sha256']==pair.BASELINE_REFERENCE_SHA
obs=result['observations']
def region_pix(region,pic):
    x,y,w,h=[k/64 for k in region['rect_px64']]
    box=[max(0,int(x)),max(0,int(y)),min(pic.width,int(x+w)),min(pic.height,int(y+h))]
    tile=pic.crop(box)
    bits=tile.tobytes()
    return {'clip_css_px':box,'rgb_sha256':pair.sha(bits),
            'distinct_rgb_colors':len(set(bits[i:i+3] for i in range(0,len(bits),3)))}
with Image.open(BytesIO(png)) as image:
    pic=image.convert('RGB')
    regions={key:[region_pix(rect,pic) for rect in obs[key]] for key in ('main','sidebar','table','header')}
result["scope"]="Original archived document and two exact CSS responses, Chromium scripts off. No native parity or dynamic chart claim."
result["regions"]=regions
result["assets"]={pair.ORIGIN+p:pair.sha(body) for p,body in pins.items()}
result["body_url"]=pair.ORIGIN+pair.DOC
print(json.dumps(result,indent=2))
