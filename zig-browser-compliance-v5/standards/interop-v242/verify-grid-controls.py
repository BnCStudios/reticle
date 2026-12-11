"""Independent empty-grid widths, named repeat topology, and held scopes."""
from pathlib import Path
from playwright.sync_api import sync_playwright
import hashlib,json,subprocess,sys
n,c=map(Path,sys.argv[1:3]); h=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert h(c)=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
row='grid-template-rows'; col='grid-template-columns'
def setup(*decl):return dict(decl)
# A current target with real child content is held, not labelled non-grid.
tests=[
 (col,'[a] 1em [b] repeat(auto-fill, [c] 25% [d]) [e] 1em [f]',setup(('display','grid'),('width','100px'),('font-size','10px')),[],False,False),
 (col,'[a] 1em [b] repeat(auto-fit, [c] 25% [d]) [e] 1em [f]',setup(('display','grid'),('width','100px'),('font-size','10px')),[],False,False),
 (row,'[a] repeat(auto-fill, [b c] 25%) [d]',setup(('display','grid'),('height','48px')),[(col,'20px')],False,False),
 (col,'[a] repeat(auto-fit, [b] 0px [c]) [d]',setup(('display','grid'),('width','0px')),[],False,False),
 (row,'[a] repeat(auto-fill, [b] 0px [c]) [d]',setup(('display','grid'),('height','3px')),[],False,False),
 (col,'[a] repeat(2, [b] 11.5px [c]) [d]',setup(('display','inline-grid'),('width','48px')),[],False,False),
 (col,'repeat(calc(1 + 3 * sign(3em - 2px)), 150px)',setup(('display','inline-grid'),('width','48px'),('font-size','1px')),[],False,False),
 (col,'repeat(calc(1 - 3 * sign(3em - 2px)), 150px)',setup(('display','inline-grid'),('width','48px'),('font-size','1px')),[],False,False),
 (col,'repeat(calc(1 + 3 * sign(3em - 2px)), 150px)',setup(('display','block'),('width','48px'),('font-size','1px')),[],False,False),
 (col,'4px 8px',setup(('display','grid'),('width','100px')),[],True,True),
 (col,'4px 8px',setup(('display','grid'),('width','auto')),[],False,True),
 (row,'1fr',setup(('display','grid'),('height','40px')),[],False,True),
 (row,'subgrid [A]',setup(('display','grid'),('height','100px')),[],False,True),
]
rows=[]
with sync_playwright() as p,p.chromium.launch(executable_path=str(c.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 with b.new_context(offline=True,service_workers='block') as cx:
  cx.route('**/*',lambda r:r.abort())
  page=cx.new_page()
  for prop,raw,style,history,have_child,hold in tests:
   page.set_content('<!doctype html><div id=target>'+('<div>child</div>' if have_child else '')+'</div>')
   valid,expected,empty=page.evaluate("""([prop,raw,setup,history])=>{const t=document.querySelector('#target');for(const [p,v] of Object.entries(setup))t.style.setProperty(p,v);for(const [p,v] of history)t.style.setProperty(p,v);t.style.setProperty(prop,raw);return [CSS.supports(prop,raw),getComputedStyle(t).getPropertyValue(prop),t.children.length===0&&t.textContent.trim()===""]}""",[prop,raw,style,history])
   ctx=dict(setup=[dict(selector='#target',property=p,value=v,inline=True) for p,v in style.items()],inline_history=[dict(property=p,value=v) for p,v in history],target_empty_grid=empty)
   z=subprocess.run([str(n.resolve())],input='\0'.join([prop,raw,json.dumps(ctx)]).encode(),capture_output=True,check=True,timeout=30)
   got=json.loads(z.stdout)
   ok=(valid and got['status']=='unsupported') if hold else (got['status']=='valid' and got['computed']==expected==got['computed_roundtrip']) if valid else got['status']=='invalid'
   rows.append(dict(property=prop,raw=raw,setup=style,history=history,target_empty_grid=empty,expected=expected,browser_supports=valid,native=got,match=ok,declared_hold=hold))
print(json.dumps(dict(native=h(n),chromium=h(c),results=rows),indent=2))
assert all(x['match'] for x in rows)
