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
 (col,'repeat(2, minmax(16px, auto))',setup(('display','grid'),('width','64px'),('min-width','128px')),setup(('width','16px'),('min-width','32px'),('max-width','56px'),('height','50px')),False),
 (col,'repeat(auto-fit, [a] 25%) [z]',setup(('display','grid'),('width','128px')),setup(('width','32px'),('height','50px')),False),
 (col,'20px repeat(auto-fit, 25%)',setup(('display','grid'),('width','128px')),setup(('width','32px'),('height','50px')),False),
 (row,'fit-content(20%)',setup(('display','grid'),('height','128px')),setup(('width','32px'),('height','74px'),('max-height','64px')),False),
 (row,'32px 1fr',setup(('display','grid'),('height','128px')),setup(('width','32px'),('height','74px'),('max-height','64px')),False),
 (row,'none',setup(('display','grid'),('height','128px')),setup(('width','32px'),('height','74px'),('max-height','64px')),False),
 (col,'minmax(min-content, calc(10% + 15px)) 10px',setup(('display','grid'),('width','100px')),setup(('width','14px'),('height','50px')),False),
 (col,'minmax(auto, 0px)',setup(('display','grid'),('width','100px')),setup(('width','16px'),('min-width','32px'),('height','50px')),False),
 (col,'repeat(auto-fill, minmax(25%, 2fr))',setup(('display','grid'),('width','80px')),setup(('width','32px'),('height','50px')),False),
 (col,'minmax(2px, 99px) 2fr',setup(('display','grid'),('width','100px')),setup(('width','14px'),('height','50px')),True),
 (row,'32px 1fr',setup(('display','grid')),setup(('width','32px'),('height','74px')),True),
]
rows=[]
with sync_playwright() as p,p.chromium.launch(executable_path=str(c.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 with b.new_context(offline=True,service_workers='block') as cx:
  cx.route('**/*',lambda r:r.abort())
  page=cx.new_page()
  for prop,raw,style,child_box,hold in tests:
   page.set_content('<!doctype html><div id=target><div id=child></div></div>')
   valid,expected,child=page.evaluate("""([prop,raw,setup,childStyle])=>{
     const t=document.querySelector('#target'), c=t.firstElementChild;
     for(const [p,v] of Object.entries(setup))t.style.setProperty(p,v);
     for(const [p,v] of Object.entries(childStyle))c.style.setProperty(p,v);
     const input=Object.fromEntries(["width","height"].map(axis=>[axis,
       {preferred:c.style.getPropertyValue(axis),minimum:c.style.getPropertyValue("min-"+axis)||"0px",maximum:c.style.getPropertyValue("max-"+axis)||"none"}]));
     t.style.setProperty(prop,raw);return [CSS.supports(prop,raw),getComputedStyle(t).getPropertyValue(prop),input];
    }""",[prop,raw,style,child_box])
   ctx=dict(setup=[dict(selector='#target',property=p,value=v,inline=True) for p,v in style.items()],single_grid_child=child)
   z=subprocess.run([str(n.resolve())],input='\0'.join([prop,raw,json.dumps(ctx)]).encode(),capture_output=True,check=True,timeout=30)
   got=json.loads(z.stdout)
   ok=(valid and got['status']=='unsupported') if hold else (got['status']=='valid' and got['computed']==expected==got['computed_roundtrip']) if valid else got['status']=='invalid'
   rows.append(dict(property=prop,raw=raw,setup=style,child=child,expected=expected,browser_supports=valid,native=got,match=ok,declared_hold=hold))
print(json.dumps(dict(native=h(n),chromium=h(c),results=rows),indent=2))
assert all(x['match'] for x in rows)
