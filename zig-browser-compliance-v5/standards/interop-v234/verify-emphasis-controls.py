"""Check real color cascade, local thickness and list serialization."""
import sys,json,hashlib,subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright
n,c=map(Path,sys.argv[1:3])
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert sha(c)=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
D='text-emphasis'; C='text-emphasis-color'
cases=[
 (D,'open',[('#target','writing-mode','vertical-rl')]),
 (D,'filled',[('#target','writing-mode','horizontal-tb')]),
 (D,'open circle red',[]),
 (D,'red sesame open',[]),
 (D,"'x' blue",[]),
 (D,'none rgb(6 56 106 / .7)',[]),
 (D,'currentcolor',[('#target','color','rebeccapurple')]),
 (D,'red blue',[]),
 (D,'dot triangle',[]),
 (D,'inherit',[('#container',D,'open sesame'),('#container','color','red'),('#target','color','blue')]),
 (D,'inherit',[('#container',D,'open sesame lime'),('#target','color','blue')]),
 (D,'unset',[('#container',D,'dot'),('#target','color','blue')]),
 (D,'light-dark(red, blue) dot',[('#target','color-scheme','dark')]),
 (C,'inherit',[('#container',C,'currentcolor'),('#container','color','red'),('#target','color','blue')]),
 (C,'inherit',[('#container',C,'rgb(251, 0, 1)'),('#target','color','blue')]),
 (C,'not-a-color',[]),
]
rows=[]
with sync_playwright() as p,p.chromium.launch(executable_path=str(c.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 with b.new_context(offline=True,service_workers='block') as cx:
  cx.route('**/*',lambda r:r.abort())
  page=cx.new_page()
  for prop,raw,setup in cases:
   page.set_content('<!doctype html><div id=container><div id=target></div></div>')
   valid,answer=page.evaluate("""([prop,raw,setup])=>{for(const [selector,p,v] of setup)document.querySelector(selector).style.setProperty(p,v);const t=document.querySelector('#target');t.style.setProperty(prop,raw);return [CSS.supports(prop,raw),getComputedStyle(t).getPropertyValue(prop)]}""",[prop,raw,setup])
   ctx=dict(target_parent='container',target_ancestry=['container'],setup=[dict(selector=s,property=p,value=v,inline=True) for s,p,v in setup])
   z=subprocess.run([str(n.resolve())],input='\0'.join([prop,raw,json.dumps(ctx)]).encode(),capture_output=True,check=True,timeout=30)
   got=json.loads(z.stdout)
   ok=(got['status']=='valid' and got['computed']==answer==got['computed_roundtrip']) if valid else got['status']=='invalid'
   hold = prop==D and raw=='filled'
   if hold:
    assert valid and answer=='dot rgb(0, 0, 0)' and got['status']=='unsupported'
   rows.append(dict(property=prop,raw=raw,setup=setup,expected=answer,browser_supports=valid,native=got,match=ok,declared_hold=hold))
print(json.dumps(dict(native=sha(n),chromium=sha(c),results=rows),indent=2))
assert sum(x['declared_hold'] for x in rows)==1 and all(x['match'] for x in rows if not x['declared_hold'])
