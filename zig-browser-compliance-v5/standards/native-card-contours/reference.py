"""Regenerate the authored fixture digests independently with the pinned shell."""
import hashlib
import io
import sys
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
SHAPES = [
    (40,64,610,363,16), (41,65,608,361,15), (39,63,612,365,17),
    (12,13,36,29,0), (8,17,52,29,2), (18,24,51,39,9), (19,21,83,87,31),
    (48,71,610,363,16), (29,41,610,363,16),
]
BLUR = '0 16px 32px -16px rgba(0,0,0,.1)'
SPREAD = '0 0 0 1px rgba(0,0,0,.1)'
LAYERS = dict(pair=BLUR+','+SPREAD, reverse=SPREAD+','+BLUR,
              blur=BLUR, spread=SPREAD, none='none')
PAPER = ('body{background:#dbe5cd}aside{position:absolute;left:5px;top:47px;'
         'width:680px;height:68px;background:#416380}section{position:absolute;'
         'left:21px;top:418px;width:690px;height:53px;background:#9d6f57}')

def capture(page, key, css, paper=False):
    bands = '<aside></aside><section></section>' if paper else ''
    page.set_content('<style>body{margin:0}'+(PAPER if paper else '')+
                     'div{position:absolute;'+css+'}</style>'+bands+'<div></div>')
    image = Image.open(io.BytesIO(page.screenshot(omit_background=not paper)))
    pixels = image.convert("RGB") if paper else image.convert("RGBA").getchannel("A")
    print(key, hashlib.sha256(pixels.tobytes()).hexdigest())

def main(exe):
    if hashlib.sha256(exe.read_bytes()).hexdigest() != PIN:
        raise ValueError('unrecognized reference binary')
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=exe,chromium_sandbox=True)
        ctx = browser.new_context(viewport=dict(width=760,height=480),
                                  device_scale_factor=1,offline=True,
                                  java_script_enabled=False,service_workers='block')
        page = ctx.new_page()
        for i,box in enumerate(SHAPES):
            css = 'left:%dpx;top:%dpx;width:%dpx;height:%dpx;border-radius:%dpx;' % box
            capture(page, 'mask_'+str(i), css+'background:'+('white' if i>=7 else 'black'))
        for host,paper in [('white',True),('transparent',True),('transparent',False)]:
            for kind,layers in LAYERS.items():
                if not paper and kind=='none':
                    continue
                css = ('left:40px;top:64.265625px;width:610px;height:363px;'
                       'border-radius:16px;background:'+host+';box-shadow:'+layers)
                capture(page, host+'_'+kind+('_rgb' if paper else '_alpha'),css,paper)
        browser.close()

if __name__ == '__main__':
    main(Path(sys.argv[1]).resolve())
