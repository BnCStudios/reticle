from playwright.sync_api import sync_playwright
from pathlib import Path
from hashlib import sha256
import json,os
where=Path(__file__).resolve().parent
fixtures=json.loads((where/'exact-inputs.json').read_bytes())
chrome=Path(os.environ['CHROMIUM_BINARY']).resolve()
pin=sha256(chrome.read_bytes()).hexdigest()
assert pin=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(chrome),chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
 c=b.new_context(offline=True,service_workers='block');page=c.new_page()
 page.set_content('<!doctype html><style></style><div>Container planner probe</div>')
 rows=[]
 for item,expect in zip(fixtures, (2,8),strict=True):
  raw=(where/item['fixture']).read_bytes();assert sha256(raw).hexdigest()==item['sha256']
  rules=page.evaluate("""source=>{
    const style=document.querySelector('style');style.textContent=source;const rules=style.sheet.cssRules;
    if(rules.length!==1 || rules[0].constructor.name!=='CSSContainerRule') return {count:0};
    return {count:rules[0].cssRules.length,prelude:rules[0].conditionText,selectors:[...rules[0].cssRules].map(r=>r.selectorText)};
  }""",raw.decode())
  assert rules['count']==expect,(item,rules)
  rows.append(dict(**item,**rules))
 print(json.dumps(dict(chromium_sha256=pin,version=b.version,held_groups=rows),indent=2))
 b.close()
