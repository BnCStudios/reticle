"""Independent computed track values and held real layout cases."""
from pathlib import Path
from playwright.sync_api import sync_playwright
import hashlib,json,subprocess,sys
n,c=map(Path,sys.argv[1:3]); h=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert h(c)=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
row='grid-template-rows'; col='grid-template-columns'; wrap='grid-template'
def target(*triples):return [('#target',*t) for t in triples]
tests=[
 (col,'[a] 2em repeat(auto-fill, [Name] 50%) [q] 3px',target(('display','block'),('font-size','12px'),('width','300px')),[(row,'2px'),(col,'5px')],False),
 (row,'[a B] minmax(calc(2em + 30%), 1fr) repeat(2, [C d] 2em)',target(('display','inline'),('font-size','12px')),[(col,'50px')],False),
 (row,'none',target(('display','block')),[(row,'3px')],False),
 (col,'initial',target(('display','flow-root')),[(row,'3px'),(col,'50px')],False),
 (col,'unset',[('body',col,'[A] 3em'),*target(('display','block'),('font-size','12px'))],[],False),
 (col,'inherit',[('body',col,'[A] 3em'),('body','font-size','18px'),*target(('display','block'),('font-size','12px'))],[],False),
 (row,'fit-content(2em)',target(('display','block'),('font-size','12px'),('height','100px')),[],False),
 (row,'repeat(auto-fill, auto)',target(('display','block')),[],False),
 (col,'repeat(2, repeat(1, 5px))',target(('display','block')),[],False),
 (col,'[A] repeat(auto-fit, 25%)',target(('display','grid'),('width','48px')),[],True),
 (row,'repeat(2, 30px)',target(('display','inline-grid'),('height','100px')),[],True),
 (row,'subgrid [A]',target(('display','block')),[],True),
 (col,'10px',target(('display','block')),[(wrap,'1px / 2px')],True),
]
rows=[]
with sync_playwright() as p,p.chromium.launch(executable_path=str(c.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 with b.new_context(offline=True,service_workers='block') as cx:
  cx.route('**/*',lambda r:r.abort())
  page=cx.new_page()
  for prop,raw,setup,history,hold in tests:
   page.set_content('<!doctype html><div id=target></div>')
   valid,expected=page.evaluate("""([prop,raw,setup,history])=>{for(const [selector,p,v] of setup)document.querySelector(selector).style.setProperty(p,v);const t=document.querySelector('#target');for(const [p,v] of history)t.style.setProperty(p,v);t.style.setProperty(prop,raw);return [CSS.supports(prop,raw),getComputedStyle(t).getPropertyValue(prop)]}""",[prop,raw,setup,history])
   ctx=dict(setup=[dict(selector=s,property=p,value=v,inline=True) for s,p,v in setup],inline_history=[dict(property=p,value=v) for p,v in history])
   z=subprocess.run([str(n.resolve())],input='\0'.join([prop,raw,json.dumps(ctx)]).encode(),capture_output=True,check=True,timeout=30)
   got=json.loads(z.stdout)
   ok=(valid and got['status']=='unsupported') if hold else (got['status']=='valid' and got['computed']==expected==got['computed_roundtrip']) if valid else got['status']=='invalid'
   rows.append(dict(property=prop,raw=raw,setup=setup,history=history,expected=expected,browser_supports=valid,native=got,match=ok,declared_hold=hold))
print(json.dumps(dict(native=h(n),chromium=h(c),results=rows),indent=2))
assert all(x['match'] for x in rows)
