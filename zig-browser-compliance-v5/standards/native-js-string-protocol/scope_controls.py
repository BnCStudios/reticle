"""Show the deliberately unimplemented native fallback, not a fake literal match."""
from hashlib import sha256
from pathlib import Path
import argparse,json,subprocess
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--native',required=True)
parser.add_argument('--chromium',required=True)
parser.add_argument('--output',required=True)
args=parser.parse_args()
cases={
 'search':'"abc".search("b")',
 'match':'"abc".match("b")[0]',
 'matchAll':'Array.from("abc".matchAll("b"))[0][0]',
}
expected={'search':1,'match':'b','matchAll':'b'}
results={}
for label,script in cases.items():
 source=script.encode()
 proc=subprocess.run([args.native,'--phase-json'],input=source,capture_output=True,timeout=10,check=True)
 result=json.loads(proc.stdout)
 assert result['error_name']=='UnsupportedSyntax' and result['phase']=='runtime' and not proc.stderr, (label,result)
 results[label]={'source_sha256':sha256(source).hexdigest(), 'native':result}
from playwright.sync_api import sync_playwright
assert sha256(Path(args.chromium).read_bytes()).hexdigest()=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
with sync_playwright() as play:
 browser=play.chromium.launch(executable_path=args.chromium,chromium_sandbox=True,headless=True)
 assert browser.new_browser_cdp_session().send('Browser.getVersion')['revision']=='@03768130ff041b65ae5b9ec12e4f1902756ffb44'
 context=browser.new_context(offline=True,service_workers='block')
 for name,source in cases.items():
  page=context.new_page()
  value=page.evaluate(source)
  assert value==expected[name]
  results[name]['chromium']=value
  page.close()
 browser.close()
Path(args.output).write_text(json.dumps(results,indent=2)+'\n')
print('3/3 real RegExp fallbacks remain explicitly unsupported by the VM.')
