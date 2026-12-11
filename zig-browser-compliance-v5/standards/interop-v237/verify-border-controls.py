"""Check physical/logical side folds, currentcolor and safe held setup."""
import sys,json,hashlib,subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright
n,c=map(Path,sys.argv[1:3])
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert sha(c)=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
contexts={'lime':[('#target','color','lime')], 'nested':[('#container','border-color','currentcolor yellow currentcolor'),('#container','color','red'),('#target','color','green')]}
replay=[('border-inline-start-color','blue'),('border-color','red blue yellow')]
cases=[
 ('border-color','currentcolor red lime red','lime',replay,False),
 ('border-color','hex-invalid red','','',False),
 ('border-color','red blue red green yellow','','',False),
 ('border-color','red blue yellow blue','lime',replay,False),
 ('border-color','inherit','nested',[],False),
 ('border-color','initial','nested',[],False),
 ('border-color','unset','nested',[],False),
 ('border-block-color','rgba(0,0,0,0) transparent','lime',replay,False),
 ('border-inline-color','currentcolor lime','lime',replay,False),
 ('border-inline-color','transparent rgb(1, 2, 3)','lime',replay,False),
 ('border-inline-color','red green blue','','',False),
 ('border-inline-end-color','CurrentColor','lime',replay,False),
 ('border-left-color','color-mix(in srgb, currentcolor, red)','lime',replay,False),
 ('border-color','color-mix(in srgb, currentcolor, red)','lime',replay,True),
 ('border-left-color','red','lime',[('border','solid blue')],True),
]
rows=[]
with sync_playwright() as p,p.chromium.launch(executable_path=str(c.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 with b.new_context(offline=True,service_workers='block') as cx:
  cx.route('**/*',lambda r:r.abort())
  page=cx.new_page()
  for prop,raw,key,history,hold in cases:
   setup=contexts.get(key,[]); history=history or []
   page.set_content('<!doctype html><div id=container><div id=target></div></div>')
   valid,expected=page.evaluate("""([prop,raw,setup,history])=>{for(const [selector,p,v] of setup)document.querySelector(selector).style.setProperty(p,v);const t=document.querySelector('#target');for(const [p,v] of history)t.style.setProperty(p,v);t.style.setProperty(prop,raw);return [CSS.supports(prop,raw),getComputedStyle(t).getPropertyValue(prop)]}""",[prop,raw,setup,history])
   ctx=dict(target_parent='container',target_ancestry=['container'],setup=[dict(selector=s,property=p,value=v,inline=True) for s,p,v in setup],inline_history=[dict(property=p,value=v) for p,v in history])
   z=subprocess.run([str(n.resolve())],input='\0'.join([prop,raw,json.dumps(ctx)]).encode(),capture_output=True,check=True,timeout=30)
   got=json.loads(z.stdout)
   ok=(valid and got['status']=='unsupported') if hold else (got['status']=='valid' and got['computed']==expected==got['computed_roundtrip']) if valid else got['status']=='invalid'
   rows.append(dict(property=prop,raw=raw,setup=setup,history=history,expected=expected,browser_supports=valid,native=got,match=ok,declared_hold=hold))
print(json.dumps(dict(native=sha(n),chromium=sha(c),results=rows),indent=2))
assert all(x['match'] for x in rows)
