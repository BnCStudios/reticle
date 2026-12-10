#!/usr/bin/env python3
"""Pinned Chromium-only authored search for actual pseudo-element paint."""
import argparse,hashlib,json
from io import BytesIO
from pathlib import Path
from PIL import Image,ImageChops
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--chromium',type=Path,required=True)
a=p.parse_args()
h=lambda x:hashlib.sha256(x).hexdigest()
exe=a.chromium.resolve(strict=True)
assert h(exe.read_bytes())=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
kinds={'text':'ordinary','search':'search','date':'2026-12-10','datetime-local':'2026-12-10T01:05',
       'time':'01:05','month':'2026-12','week':'2026-W50','number':'7','color':'#000000'}
pseudos=['::-webkit-date-and-time-value','::-webkit-datetime-edit']
template="""<!doctype html><meta charset=utf-8><style>
body{margin:0;} input{display:block; height:35px;width:200px;padding:0;margin:0;}
</style>"""
fixtures={k:{'base':template+f'<input class="form-control" type="{k}" value="{v}">'}
          for k,v in kinds.items()}
for k,variant in fixtures.items():
    for i,pseudo in enumerate(pseudos):
        variant[str(i)]=variant['base']+f'<style>.form-control{pseudo}{{background:rgb(1,241,2)!important;min-width:175px!important;height:25px!important}}</style>'
results={}
with sync_playwright() as pw:
    br=pw.chromium.launch(executable_path=str(exe),chromium_sandbox=True)
    ctx=br.new_context(offline=True,java_script_enabled=False,service_workers='block',
                       viewport={'width':240,'height':64})
    pg=ctx.new_page()
    capability=pg.evaluate('p=>p.map(x=>CSS.supports("selector(input"+x+")"))',pseudos)
    for k,variants in fixtures.items():
        rasters={}
        for variant,markup in variants.items():
            pg.set_content(markup,wait_until='load')
            rasters[variant]=Image.open(BytesIO(pg.screenshot())).convert('RGB')
        base=rasters['base']; rows=[]
        for i,pseudo in enumerate(pseudos):
            raster=rasters[str(i)]; d=ImageChops.difference(base,raster)
            difference=d.tobytes()
            rgb=raster.tobytes()
            rows.append(dict(pseudo=pseudo,differing_pixels=sum(bool(any(difference[x:x+3])) for x in range(0,len(difference),3)),
                             indicator_pixels=sum(rgb[x:x+3]==bytes((1,241,2)) for x in range(0,len(rgb),3)),
                             baseline_sha256=h(base.tobytes()),variant_sha256=h(raster.tobytes())))
        results[k]=rows
    br.close()
print(json.dumps(dict(schema=1,chromium_sha256=h(exe.read_bytes()),
    authored_fixture_scope='Pinned stock Chromium only, visible form controls, no pages, no official test credit',
    css_supports_selector=dict(zip(pseudos,capability)),results=results),indent=2))
