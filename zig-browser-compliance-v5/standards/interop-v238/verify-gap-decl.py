"""Unchanged original direct-WPT setters and roundtrips against pure Zig."""
import hashlib,json,pathlib,subprocess,sys
from playwright.sync_api import sync_playwright
root,c,n,ledger=map(pathlib.Path,sys.argv[1:])
known=set(json.loads(ledger.read_bytes())['verified_urls'])
sha=lambda x:hashlib.sha256(x).hexdigest()
assert sha(c.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
reporter=b'\nadd_completion_callback((tests,status)=>window.wptReceipt={status:status.status,results:tests.map(t=>({name:t.name,status:t.status,message:t.message}))});\n'
fixtures=['gap-decorations-rule-shorthand-from-longhands.tentative','gap-decorations-rule-shorthand-roundtrip.tentative']
out={}
with sync_playwright() as pw,pw.chromium.launch(executable_path=str(c.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 for f in fixtures:
  q='/css/css-gaps/parsing/'+f+'.html'
  assert q not in known
  env=b.new_context(offline=True,service_workers='block')
  served={}; denied=[]
  def serve(r):
   prefix='https://wpt.test';path=r.request.url[len(prefix):] if r.request.url.startswith(prefix+'/') else ''
   if path not in [q,'/resources/testharnessreport.js','/resources/testharness.js']:
    denied.append(path); return r.abort()
   data=(root/path[1:]).read_bytes();served[path]=sha(data)
   if path.endswith('report.js'):data+=reporter
   r.fulfill(body=data,content_type='text/html' if path==q else 'application/javascript')
  env.route('**/*',serve)
  page=env.new_page(); assert page.goto('https://wpt.test'+q).ok
  page.wait_for_function('window.wptReceipt',timeout=3000)
  oracle=page.evaluate('()=>window.wptReceipt')
  assert not denied and len(served)==3 and oracle['status']==0
  if 'from-longhands' in f:
   # The lexical globals are the arrays consumed by the fixture itself.
   cases=page.evaluate('()=>Object.keys(rule_properties).flatMap(p=>testCases.map(c=>({...c,property:p})))')
  else:
   cases=page.evaluate('''()=>Array.from(rule_properties,p=>{
      const el=document.createElement('div');document.body.appendChild(el);
      const expected=getComputedStyle(el).getPropertyValue(p);
      el.remove();return {property:p,expected};
   })''')
  assert len(cases)>0 and len(cases)==len(oracle['results'])
  rows=[]
  for case,ref in zip(cases,oracle['results'],strict=True):
   prop=case['property']; p=prop.removesuffix('-rule') if prop!='rule' else 'both'
   assert ref['name'].startswith(prop+' ')
   data=dict(rule=p)
   if 'width' in case:
    data['parts']=[case[x] for x in ('width','style','color')]
    assert all(x in ref['name'] for x in data['parts'])
   qn=subprocess.run([str(n.resolve())],input=json.dumps(data).encode(),capture_output=True,check=True,timeout=15)
   got=json.loads(qn.stdout)
   rows.append(dict(original=case,reference=ref,native=got,match=ref['status']==0 and got['computed']==case['expected']==got['specified']))
  out[q]=dict(served=served,reference=oracle,rows=rows,qualifies=all(x['match'] for x in rows))
  env.close()
print(json.dumps(dict(native_sha256=sha(n.read_bytes()),fixtures=out),indent=2))
assert all(x['qualifies'] for x in out.values())
