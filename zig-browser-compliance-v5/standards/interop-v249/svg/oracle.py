from pathlib import Path
import hashlib,json,sys
from playwright.sync_api import sync_playwright
d=Path(__file__).parent
p=Path(sys.argv[1]).resolve(strict=True)
expected="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
assert hashlib.sha256(p.read_bytes()).hexdigest()==expected
src=(d/"authored.html").read_text()
rows=[]
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(p),chromium_sandbox=True)
    for w in [639,640,641,642]:
        pn=browser.new_page(viewport={"width":w,"height":100},offline=True,service_workers="block")
        seen=[];pn.on('request',lambda r: seen.append(r.url))
        pn.set_content(src)
        got=pn.evaluate("""() => {
          const dim=e=>{const b=e.getBoundingClientRect();return [b.x,b.y,b.width,b.height].map(x=>x*64)};
          const a=document.querySelector('svg'), c=getComputedStyle(a);
          return {heading:dim(document.querySelector('h1')), owner:dim(document.getElementById('owner')),
             svg:dim(a), offsetParent:a.parentElement.id, insets:[c.right,c.bottom], cssFill:c.fill}
        }""")
        assert not seen
        rows.append(dict(width=w,**got))
        pn.close()
print(json.dumps(dict(chromium_sha256=expected,html_sha256=hashlib.sha256(src.encode()).hexdigest(),rows=rows),indent=2))
