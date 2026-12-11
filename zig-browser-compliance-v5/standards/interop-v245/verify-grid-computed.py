"""Audit untouched archived computed-value WPTs against the scoped Zig probe."""
import argparse,hashlib,json,subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser();p.add_argument('wpt',type=Path);p.add_argument('reference',type=Path);p.add_argument('native',type=Path);p.add_argument('ledger',type=Path)
a=p.parse_args();sha=lambda s:hashlib.sha256(s).hexdigest()
assert a.wpt.name=='wpt-87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
assert sha(a.reference.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
known=set(json.loads(a.ledger.read_bytes())['verified_urls'])
def targets():
 for name in ("/css/css-grid/parsing/grid-template-"+axis+"-computed"+suffix+".html" for axis in ("columns","rows") for suffix in ("","-nogrid","-withcontent")):
  assert name not in known
  yield name,(a.wpt/name[1:]).read_bytes()
helper='/css/support/computed-testcommon.js'
report='/resources/testharnessreport.js'
allowed=['/resources/testharness.js',report,helper]
reporter=b'\nadd_completion_callback((tests,status)=>window.wptReceipt={status:status.status,results:tests.map(t=>({name:t.name,status:t.status,message:t.message}))});\n'
wrapper=b"""
window.computedOperations=[];
const originalComputedTest = window.test_computed_value;
window.test_computed_value = function(...args) {
  const inlineHistory=[];const e=document.getElementById("target"), rules=Array.from(document.styleSheets).flatMap(s=>Array.from(s.cssRules));
  let flat = [], unsupported=(!e || e.localName!=="div" || !(e.parentElement.localName==="body" || (e.parentElement.id==="container" && e.parentElement.localName==="div" && e.parentElement.parentElement.localName==="body")));
  if(e) {
    for(const r of rules) {
      if(!r.selectorText){unsupported=true;continue;}
      if(e.matches(r.selectorText))for(const property of r.style) {
        if(r.style.getPropertyPriority(property)){unsupported=true;}
        flat.push({selector:r.selectorText,property,value:r.style.getPropertyValue(property)});
      }
      if(!e.matches(r.selectorText)) for(let x=e.parentElement;x;x=x.parentElement) {
        if(!x.matches(r.selectorText))continue;
        for(const property of r.style) {
          if(r.style.getPropertyPriority(property)){unsupported=true;}
          flat.push({selector:r.selectorText,property,value:r.style.getPropertyValue(property)});
        }
      }
    }
    
    // The original helper explicitly clears precisely the queried property
    // before each set. No prior other property or shorthand side is dropped.
    
    for(const property of e.style) {
      const track = p => /^grid-template-(?:rows|columns)$/.test(p);
      const shorthand = track(args[0]) && track(property);
      if((property!==args[0] && !shorthand) || e.style.getPropertyPriority(property))unsupported=true;
      inlineHistory.push({property,value:e.style.getPropertyValue(property)});
    }


  }
  // Establish the actual default auto-placed direct-child source. Never
  // read browser used dimensions to feed the native sizing implementation.
  let childBox=null;
  const child=e?.children.length===1?e.firstElementChild:null;
  if(child && child.localName==="div" && child.attributes.length===1 && child.id &&
     child.children.length===0 && e.textContent.trim()==="" &&
     rules.every(r=>r.selectorText && !r.selectorText.includes("::"))) {
    const found={};
    const allowedChild=new Set(["width","min-width","max-width","height","min-height","max-height"]);
    let safe=true;
    for(const r of rules) if(child.matches(r.selectorText)) {
      if(r.selectorText!=="#"+child.id) safe=false;
      for(const property of r.style) {
        if(!allowedChild.has(property) || r.style.getPropertyPriority(property)) safe=false;
        found[property]=r.style.getPropertyValue(property);
      }
    }
    if(safe && found.width && found.height) childBox=Object.fromEntries(["width","height"].map(axis=>
        [axis,{preferred:found[axis],minimum:found["min-"+axis]??"0px",maximum:found["max-"+axis]??"none"}]));
  }
  const result=originalComputedTest.apply(this,args);
  const reference=e?getComputedStyle(e).getPropertyValue(args[0]):null;
  window.computedOperations.push({args,flat,inlineHistory,unsupported,serialized:reference,parent:e.parentElement.id==="container"?"container":"body", emptyGrid:e.children.length===0 && e.textContent.trim()==="" &&
    rules.every(r=>r.selectorText && !r.selectorText.includes("::")), childBox});
  return result;
};
"""
rows={}
with sync_playwright() as pw,pw.chromium.launch(executable_path=str(a.reference.resolve()),chromium_sandbox=True,
  args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 for url,source in targets():
  with b.new_context(offline=True,service_workers='block') as cx:
   seen=[];missing=[]
   def serve(r):
    prefix='https://wpt.test'
    req=r.request.url
    path=req[len(prefix):] if req.startswith(prefix+'/') else ''
    if path not in [url,*allowed]:
     missing.append(req);return r.abort()
    data=source if path==url else (a.wpt/path[1:]).read_bytes()
    seen.append([path,sha(data)])
    addition=reporter if path==report else wrapper if path==helper else b''
    r.fulfill(body=data+addition,content_type='text/html' if path==url else 'application/javascript')
   cx.route('**/*',serve)
   page=cx.new_page()
   state={'source_sha256':sha(source)}
   try:
    assert page.goto('https://wpt.test'+url,timeout=30000).ok
    page.wait_for_function('window.wptReceipt',timeout=2500)
    receipt=page.evaluate('()=>window.wptReceipt')
    operations=page.evaluate('()=>window.computedOperations??[]')
    state.update(reference=receipt,operations=operations)
    if not operations or receipt['status']!=0 or len(receipt['results'])!=len(operations) or missing:
     state['held']='unsupported fixture context or incomplete reporter'
    else:
     for row,expect in zip(operations,receipt['results'],strict=True):
      args=row['args']
      if row['unsupported'] or len(args) not in (2,3) or args[0] not in expect['name'] or not all(isinstance(x,str) for x in args[:2]):
       row['match']=False
       continue
      exp=args[2] if len(args)==3 else args[1]
      choices=exp if isinstance(exp,list) else [exp]
      z=subprocess.run([str(a.native.resolve())],input='\0'.join([*args[:2],json.dumps({'setup':row['flat'],'target_parent':row['parent'],'target_ancestry':['container'] if row['parent']=='container' else [],'inline_history':row['inlineHistory'],'target_empty_grid':row['emptyGrid'],'single_grid_child':row['childBox']})]).encode(),capture_output=True,timeout=35)
      n=json.loads(z.stdout) if z.returncode==0 else {'exit':z.returncode,'status':'native-error'}
      row.update(native=n,match=expect['status']==0 and n['status']=='valid' and n.get('computed') in choices and n.get('computed')==row['serialized'] and n.get('computed_roundtrip')==n.get('computed'))
     state['qualifies']=all(row.get('match',False) for row in operations)
   except Exception as e:
    state['held']=type(e).__name__
   state['requests']=seen
   state['unserved_requests']=missing
   rows[url]=state
   print(url,len(state.get('operations',[])),sum(r.get('match',False) for r in state.get('operations',[])),state.get('qualifies',False),file=__import__('sys').stderr,flush=True)
print(json.dumps({'probe_sha256':sha(a.native.read_bytes()),'chromium_sha256':sha(a.reference.read_bytes()),
                 'wpt_revision':'87fa1c988337be8a0629c8f78d7a89c8d29d8c32','fixtures':rows},indent=2))
