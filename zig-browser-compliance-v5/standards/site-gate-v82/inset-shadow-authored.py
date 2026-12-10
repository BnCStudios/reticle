#!/usr/bin/env python3
"""One orthogonal authored guard for the archive's actual stripe semantics."""
import argparse
from io import BytesIO
import hashlib
import json
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--chromium',type=Path,required=True)
a=p.parse_args()
sha=lambda b:hashlib.sha256(b).hexdigest()
exe=a.chromium.resolve(strict=True)
assert sha(exe.read_bytes())=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
body=Path(__file__).with_name('inset-shadow-authored.html').read_bytes()
with sync_playwright() as pw:
    br=pw.chromium.launch(executable_path=str(exe),chromium_sandbox=True)
    ctx=br.new_context(offline=True,java_script_enabled=False,service_workers='block',
                       viewport={'width':128,'height':112})
    url='https://inset-shadow.invalid/'
    def intercept(r):
        if r.request.url==url:
            r.fulfill(status=200,body=body,content_type='text/html')
        else:
            r.abort()
    ctx.route('**/*',intercept)
    page=ctx.new_page()
    assert page.goto(url).ok
    positions=page.evaluate('''() => [...document.querySelectorAll('div')].map(e => {
        const r=e.getBoundingClientRect();
        return {id:e.id, x:r.left,y:r.top,width:r.width,height:r.height,
            target:document.elementFromPoint(r.left+5,r.top+5)?.getAttribute('href'),
            shadow:getComputedStyle(e).boxShadow};
    })''')
    rgb=Image.open(BytesIO(page.screenshot())).convert('RGB')
    br.close()
for row in positions:
    x,y=row['x'],row['y']
    for name, dx,dy in [('border',0,8),('padding',2,8),('content',10,8),('child',5,5)]:
        row[name]=rgb.getpixel((x+dx,y+dy))
    assert [row['width'],row['height']]==[32,24]
    assert row['border']==(0,0,255) and row['child']==(255,0,0)
    assert row['target']=='#'+row['id']
    pad_expected={'plain':255,'striped':242,'transparent':255,'partial':0}[row['id']]
    ctr_expected=242 if row['id']=='striped' else 255
    assert row['padding']==(pad_expected,)*3 and row['content']==(ctr_expected,)*3
print(json.dumps(dict(schema=1,scope="Authored Chromium-only shadow paint/hit ordering",
 body_sha256=sha(body),chromium_sha256=sha(exe.read_bytes()),rgb_sha256=sha(rgb.tobytes()),rows=positions),indent=2))
