"""Native CSSOM shadow values and independent pinned Chromium controls."""
import json,hashlib,sys,subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright
native,ch=map(Path,sys.argv[1:3])
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert sha(ch)=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
cases=[
 ('box-shadow','1px 2px',[]),('box-shadow','none',[]),
 ('box-shadow','inset -3px 4px 0px -2px transparent',[]),
 ('box-shadow','1px 2px, inset red -4px 6px 1px -2px',[('#target','color','rebeccapurple')]),
 ('box-shadow','calc(1em - 2px) -1em calc(0.5em - 12px) 1rem',[('#target','font-size','20px')]),
 ('box-shadow','1px 2px currentcolor',[('#target','color','rgba(12, 23, 34, 0.5)')]),
 ('box-shadow','1px 2px light-dark(black, white)',[('#target','color-scheme','dark')]),
 ('box-shadow','initial',[('#container','box-shadow','1px 2px')]),
 ('box-shadow','inherit',[('#container','box-shadow','1em 2em'),('#container','font-size','20px'),('#target','font-size','40px'),('#target','color','lime')]),
 ('box-shadow','unset',[('#container','box-shadow','1px 2px')]),
 ('text-shadow','1px 2px, lime 3px 4px',[('#target','color','blue')]),
 ('text-shadow','inherit',[('#container','text-shadow','currentcolor 1em 2em'),('#container','font-size','20px'),('#container','color','red'),('#target','font-size','40px'),('#target','color','blue')]),
 ('text-shadow','unset',[('#container','text-shadow','currentcolor 1px 2px'),('#target','color','blue')]),
 ('text-shadow','rgb(15 45 90 / .4) 1px 2px',[]),
 ('text-shadow','-1px 2px calc(1px - 2px)',[]),
 ('box-shadow','4em 1px',[('#target','font-size','17px')]),
 ('box-shadow','0 0',[]),('text-shadow','0px 0px 0px',[]),
 ('box-shadow','10% 0',[]),('box-shadow','1px 2px -3px',[]),
 ('box-shadow','1px 2px red blue',[]),('text-shadow','inset 1px 2px',[]),
 ('text-shadow','1px 2px 3px 4px',[]),
]
rows=[]
with sync_playwright() as p,p.chromium.launch(executable_path=str(ch.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 with b.new_context(offline=True,service_workers='block') as c:
  page=c.new_page();c.route('**/*',lambda r:r.abort())
  for name,v,decls in cases:
   page.set_content('<!doctype html><div id=container><div id=target></div></div>')
   supported,expected=page.evaluate("""([name,value,decls])=>{for(const [sel,p,v] of decls)document.querySelector(sel).style.setProperty(p,v);const el=document.querySelector('#target');el.style.setProperty(name,value);return [CSS.supports(name,value),getComputedStyle(el).getPropertyValue(name)];}""",[name,v,decls])
   ctx=dict(target_parent='container',target_ancestry=['container'],setup=[dict(selector=s,property=k,value=x,inline=True) for s,k,x in decls])
   r=subprocess.run([str(native)],input='\0'.join([name,v,json.dumps(ctx)]).encode(),capture_output=True,check=True,timeout=25)
   result=json.loads(r.stdout)
   match=(result['status']=='valid' and result['computed']==result['computed_roundtrip']==expected) if supported else result['status']=='invalid'
   rows.append(dict(property=name,specified=v,setup=decls,reference_supported=supported,reference=expected,native=result,match=match))
print(json.dumps(dict(native=sha(native),chromium=sha(ch),results=rows),indent=2))
assert all(r['match'] for r in rows),[r for r in rows if not r['match']]
