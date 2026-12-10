import itertools,sys
from pathlib import Path
from playwright.sync_api import sync_playwright
params=list(itertools.product([200,255,256,257,258,259,260,263,271,320,321,327],[False,True],[(False,True,True,True),(False,True,False,True),(True,True,True,True),(False,False,True,False),(False,False,False,False)]))
with sync_playwright() as s:
 b=s.chromium.launch(executable_path=sys.argv[1],chromium_sandbox=True,args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
 p=b.new_page(offline=True)
 outputs=p.evaluate("""params=>{
 return params.map(([w,rev,flags])=>{
   document.body.style.margin='0';
   const main=document.body.appendChild(document.createElement('main'));
   main.style.cssText='display:flex;justify-content:flex-end;flex-wrap:wrap;width:'+w/64+'px;flex-direction:'+(rev?'row-reverse':'row');
   const result=[];
   for(let i=0;i<2;i++){
    const e=main.appendChild(document.createElement('i'));
    e.style.cssText='width:2px;height:1px;flex:none';
    if(flags[i*2])e.style.marginLeft='auto';
    if(flags[i*2+1])e.style.marginRight='auto';
   }
   for(const e of main.children){ const r=e.getBoundingClientRect(); result.push(Math.round(r.x*64),Math.round((r.y-main.getBoundingClientRect().y)*64));}
   main.remove(); return result;
 })
}""",params)
 b.close()
print('pub const matrix = [_]struct{ u32, bool, [4]bool, [4]u32 }{')
for (w,rev,flags),r in zip(params,outputs):
 z=lambda xs:', '.join(str(x).lower() for x in xs)
 print(f'    .{{ {w}, {str(rev).lower()}, .{{ {z(flags)} }}, .{{ {z(r)} }} }},')
print('};')
