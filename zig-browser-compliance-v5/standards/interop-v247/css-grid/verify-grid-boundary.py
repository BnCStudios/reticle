"""Prove specified-only retention and atomic bounded typed setter refusal."""
from pathlib import Path
from playwright.sync_api import sync_playwright
import hashlib,json,subprocess,sys
n,c,o=map(Path,sys.argv[1:4]); h=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert h(c)=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
raw=' '.join(f'[xxxxxxx{i}] "a"' for i in range(16))
old=json.loads(subprocess.run([str(o.resolve())],input=('grid-template\0'+raw).encode(),capture_output=True,check=True).stdout)
q=dict(property='grid-template',raw=raw,longhands=[],setup=[dict(property='grid-template-rows',raw='14px'),dict(property='color',raw='red')])
new=json.loads(subprocess.run([str(n.resolve())],input=json.dumps(q).encode(),capture_output=True,check=True).stdout)
with sync_playwright() as p,p.chromium.launch(executable_path=str(c.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 with b.new_context(offline=True,service_workers='block') as cx:
  page=cx.new_page()
  page.set_content('<!doctype html><div id=target></div>')
  ref=page.evaluate("""a=>{const s=document.querySelector('#target').style;s.setProperty('grid-template',a);return {
     supported:CSS.supports('grid-template',a),shorthand:s.getPropertyValue('grid-template'),rows:s.getPropertyValue('grid-template-rows')};}""",raw)
assert old['status']=='valid' and old['serialized']==raw and ref['supported'] and ref['shorthand']==raw
assert new['accepted'] and not new['declaration_admitted'] and new['before_count']==new['set_count']==new['after_count']==2
assert new['before_text']==new['after_text'] and 'grid-template-rows: 14px;' in new['after_text']
assert len(raw)==245 and len(ref['rows'])==261
print(json.dumps(dict(chromium_sha256=h(c),old_native_sha256=h(o),new_native_sha256=h(n),request=q,old=old,native=new,reference=ref),indent=2))
