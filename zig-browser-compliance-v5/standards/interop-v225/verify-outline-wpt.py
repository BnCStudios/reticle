import argparse, hashlib, json, pathlib, subprocess
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser()
p.add_argument('root',type=pathlib.Path);p.add_argument('chromium',type=pathlib.Path)
p.add_argument('--specified',type=pathlib.Path);p.add_argument('--computed',type=pathlib.Path)
a=p.parse_args()
root=a.root.resolve()
sha=lambda x:hashlib.sha256(x).hexdigest()
assert root.name=='wpt-87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
assert sha(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
fixtures=sorted("/"+str(x.relative_to(root)) for x in root.glob("css/css-ui/parsing/outline-*.html") if "shorthand" not in x.name)
allowed=['/resources/testharness.js','/resources/testharnessreport.js','/css/support/parsing-testcommon.js','/css/support/computed-testcommon.js']
reporter=b'\nadd_completion_callback((tests,status)=>window.wptReceipt={status:status.status,results:tests.map(t=>({name:t.name,status:t.status,message:t.message}))});\n'
wrappers=b'\nwindow.cssOperations=[]; window.computedSetups=[]; for(const k of ["test_valid_value","test_invalid_value","test_computed_value"]){const original=window[k];if(typeof original==="function")window[k]=function(...args){cssOperations.push({op:k,args}); if(k==="test_computed_value"){ const e=document.getElementById("target"); const ruleList=Array.from(document.styleSheets).flatMap(s=>Array.from(s.cssRules)); const setup=ruleList.filter(r=>r.selectorText && e.matches(r.selectorText)).flatMap(r=>Array.from(r.style).map(property=>({selector:r.selectorText,property,value:r.style.getPropertyValue(property)}))); computedSetups.push(setup); }return original.apply(this,args)}}\n'
records={}
with sync_playwright() as pw,pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 for f in fixtures:
  if not (root/f[1:]).exists(): continue
  ctx=b.new_context(offline=True,service_workers='block')
  seen=[]
  def serve(r):
   u=r.request.url
   if not u.startswith('https://wpt.test/'): return r.abort()
   rel=u[len('https://wpt.test'):]
   if rel not in [f,*allowed]:return r.abort()
   data=(root/rel[1:]).read_bytes();seen.append([rel,sha(data)])
   if rel==allowed[1]:data+=reporter
   if rel in allowed[2:]:data+=wrappers
   r.fulfill(body=data,content_type='text/html' if rel==f else 'application/javascript')
  ctx.route('**/*',serve)
  page=ctx.new_page();assert page.goto('https://wpt.test'+f).ok
  page.wait_for_function('window.wptReceipt',timeout=8000)
  receipt=page.evaluate('()=>wptReceipt'); operations=page.evaluate('()=>cssOperations'); setups=page.evaluate('()=>computedSetups'); idx=0
  assert len(receipt["results"])>=len(operations) and len(operations)>0 and receipt["status"]==0
  for op,t in zip(operations,receipt['results']):
   assert op['args'][0] in t['name'],(op,t)
   kind=op['op']; args=op['args']
   exe=a.computed if kind=='test_computed_value' else a.specified
   if not exe: continue
   payload='\0'.join([*args[:2], json.dumps({'setup':setups[idx]})] if kind=='test_computed_value' else args[:2]).encode()
   if kind=='test_computed_value': idx+=1
   z=subprocess.run([str(exe.resolve())],input=payload,capture_output=True)
   n=json.loads(z.stdout) if z.returncode==0 else {'status':'native-error','exit':z.returncode}
   if kind=='test_invalid_value': match=n['status']=='invalid'
   else:
    exp=args[2] if len(args)>2 else args[1]
    match=n['status']=='valid' and n.get('computed' if kind=='test_computed_value' else 'serialized') in ([exp] if isinstance(exp,str) else exp)
   op.update(native=n,match=match)
  direct=[]
  if f.endswith('/outline-width-computed.html'):
   s=(root/f[1:]).read_text()
   assert len(receipt['results'])==len(operations)+1 and len(operations)==8
   assert "target.style['outline-width'] = '10px';" in s and "target.style['outline-style'] = 'none';" in s and "assert_equals(getComputedStyle(target)['outline-width'], '10px');" in s
   assert receipt['results'][-1]['name']=='outline-width is independent of the value of outline-style'
   if a.computed:
    direct_context={'setup':[*setups[-1], {'selector':'#target','property':'outline-style','value':'none','inline':True}]}
    z=subprocess.run([str(a.computed.resolve())],input='\0'.join(['outline-width','10px',json.dumps(direct_context)]).encode(),capture_output=True,check=True)
    n=json.loads(z.stdout)
    direct=[{'op':receipt['results'][-1]['name'],'context':direct_context,'native':n,'match':n['status']=='valid' and n['computed']==n['computed_roundtrip']=='10px'}]
  records[f]={'source_sha256':sha((root/f[1:]).read_bytes()),'expected_requests':seen,'reference':receipt,'operations':operations,'setups':setups,'direct':direct}
  ctx.close()
print(json.dumps(records,indent=2,ensure_ascii=False))
