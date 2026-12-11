from pathlib import Path
import hashlib,io,json,sys
from PIL import Image
from playwright.sync_api import sync_playwright
d=Path(__file__).parent
p=Path(sys.argv[1]).resolve(strict=True)
expected="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
assert hashlib.sha256(p.read_bytes()).hexdigest()==expected
source=(d/'owned-groups.html').read_bytes()
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(p),chromium_sandbox=True)
    page=browser.new_page(viewport={"width":120,"height":100},offline=True,service_workers="block")
    seen=[];page.on("request",lambda r:seen.append(r.url))
    page.set_content(source.decode())
    state=page.evaluate("""() => [...document.querySelectorAll('section,aside,main')].map(e=>{const b=e.getBoundingClientRect();return [b.x,b.y,b.width,b.height,getComputedStyle(e).opacity]})""")
    assert state==[[0,0,20,10,"0.5"],[0,10,20,10,"0.25"],[0,20,20,10,"1"]] and not seen
    im=Image.open(io.BytesIO(page.screenshot())).convert("RGB")
report=dict(chromium_sha256=expected,html_sha256=hashlib.sha256(source).hexdigest(),boxes=state,colors=[im.getpixel(p) for p in [(0,0),(4,14),(0,23),(40,30)]],rgb_sha256=hashlib.sha256(im.tobytes()).hexdigest())
print(json.dumps(report,indent=2))
