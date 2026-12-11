# Replay unchanged official shorthand fixtures and compare native declaration operations.
import argparse, hashlib, json, pathlib, subprocess
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser()
p.add_argument('root',type=pathlib.Path);p.add_argument('chromium',type=pathlib.Path)
p.add_argument("--probe",type=pathlib.Path)
a=p.parse_args()
root=a.root.resolve()
sha=lambda x:hashlib.sha256(x).hexdigest()
assert root.name=='wpt-87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
assert sha(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
fixtures=sorted("/"+str(x.relative_to(root)) for x in root.glob("css/css-align/parsing/place-*-shorthand.html"))
allowed=["/resources/testharness.js","/resources/testharnessreport.js","/css/support/shorthand-testcommon.js"]
reporter=b'\nadd_completion_callback((tests,status)=>window.wptReceipt={status:status.status,results:tests.map(t=>({name:t.name,status:t.status,message:t.message}))});\n'
wrappers=b'\nwindow.cssOperations=[];const setter=test_shorthand_value;test_shorthand_value=(...args)=>{cssOperations.push(args);return setter(...args)};\n'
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
   if rel==allowed[2]:data+=wrappers
   r.fulfill(body=data,content_type='text/html' if rel==f else 'application/javascript')
  ctx.route('**/*',serve)
  page=ctx.new_page();assert page.goto('https://wpt.test'+f).ok
  page.wait_for_function('window.wptReceipt',timeout=8000)
  receipt=page.evaluate('()=>wptReceipt'); operations=page.evaluate('()=>cssOperations')
  assert len(receipt["results"])==sum(len(x[2])+1 for x in operations) and receipt["status"]==0
  native=[]
  if a.probe:
   for shorthand,raw,expected in operations:
    def call(key=None, with_actions=()):
     req={"op":"declarations","decl_actions":[{"action":"set","property":shorthand,"value":raw},*with_actions]}
     if key is not None: req["property"]=key
     run=subprocess.run([str(a.probe.resolve())],input=json.dumps(req).encode(),capture_output=True)
     return json.loads(run.stdout) if run.returncode==0 else {"status":"native-error","exit":run.returncode}
    actual={}
    for k,v in expected.items():
     x=call(k); actual[k]={"value":x.get("text"),"status":x["status"]}
     if x["status"]=="valid":
      acts=[{"action":"remove","property":k},{"action":"set","property":k,"value":x["text"]}]
      actual[k]["round_trip"]=call(k,acts).get("text")
    actual["after_remove"]=call(with_actions=[{"action":"remove","property":k} for k in expected]).get("count")
    actual["supported"]=call().get("status")=="valid" and call().get("count")==len(expected)
    actual["match"]=all(actual[k]=={"status":"valid","value":v,"round_trip":v} for k,v in expected.items()) and actual["after_remove"]==0 and actual["supported"]
    native.append(actual)
  records[f]={"source_sha256":sha((root/f[1:]).read_bytes()),"expected_requests":seen,"reference":receipt,"operations":operations,"native":native}
  ctx.close()
print(json.dumps(records,indent=2,ensure_ascii=False))
