"""Re-run the frozen authored inputs in the same held offline Chromium."""
import hashlib,json,sys
from pathlib import Path
from playwright.sync_api import sync_playwright
d=Path(__file__).resolve().parent
chrome=Path(sys.argv[1])
proof=json.loads((d/'chromium-boundary.json').read_text())
assert hashlib.sha256(chrome.read_bytes()).hexdigest()=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(chrome),chromium_sandbox=True,headless=True)
 assert b.new_browser_cdp_session().send("Browser.getVersion")==proof["chrome"]
 for zone,want in proof['contexts'].items():
  context=b.new_context(timezone_id=zone,offline=True,service_workers='block')
  page=context.new_page()
  results=page.evaluate('''ss=>ss.map(s=>{const p=Date.parse(s),d=new Date(s);return {input:s,parse:Number.isNaN(p)?'NaN':p,constructed:Number.isNaN(d.valueOf())?'NaN':d.valueOf()};})''',[row['input'] for row in want])
  assert results==want,zone
  context.close()
 b.close()
print('51 strings matched in each of two actual Chromium time zones.')
