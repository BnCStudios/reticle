from hashlib import sha256
from pathlib import Path
from io import BytesIO
import json
import sys
from PIL import Image
from playwright.sync_api import sync_playwright
chrome, wpt = map(Path, sys.argv[1:])
def sha(blob):
    return sha256(blob).hexdigest()
results = {}
with sync_playwright() as driver:
    b = driver.chromium.launch(executable_path=str(chrome.resolve()), chromium_sandbox=True,
                               args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    for stem in ('multiple-conditions-001','display-in-container'):
        imgs, source = [], []
        for name in (stem, stem+'-ref'):
            body = (wpt/(name+'.html')).read_bytes()
            assert b'<script' not in body.lower() and b'rel="stylesheet"' not in body.lower()
            c=b.new_context(viewport={'width':512,'height':400},offline=True,java_script_enabled=False,service_workers="block")
            p=c.new_page()
            p.route('**/*',lambda route:route.fulfill(status=200,body=body,content_type='text/html') if route.request.url=='https://fixture.invalid/'+name+'.html' else route.abort())
            assert p.goto('https://fixture.invalid/'+name+'.html').ok
            imgs.append(Image.open(BytesIO(p.screenshot())).convert('RGB').tobytes())
            source.append(sha(body))
            c.close()
        results[stem]={'html_sha256':source,'chromium_rgb_sha256':list(map(sha,imgs)),
                       'chromium_ref_match':imgs[0]==imgs[1]}
    b.close()
print(json.dumps(results,indent=2))
