"""Compare flow percentage resolution without feeding Chromium geometry to Zig."""
import hashlib,json,subprocess,sys
from pathlib import Path
from playwright.sync_api import sync_playwright
native,chromium=map(Path,sys.argv[1:3])
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert sha(chromium)=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
cases=[
 ("margin","30%",200,0,40),("margin-top","30%",320,270,10),
 ("margin-right","-25%",360,190,20),("margin-bottom","10%",100,0,16),
 ("margin-left","calc(25% + 1em)",250,100,30),("margin","calc(-25% + 2px) 16.5px",225,90,15),
 ("margin","10% 20% 30% 40%",250,10,18),("margin","25%",0,200,24),
 ("margin","10.5% 2px",200,10,24),("margin","3vw",180,60,16),
 ("padding","10% 20%",300,150,20),("padding-top","5%",240,100,24),
 ("padding-right","calc(4% + 3px)",225,0,16),("padding-bottom","1em",540,21,22),
 ("padding-left","35%",180,80,24),("padding","calc(20% - 40px)",100,10,16),
]
def native_call(name,raw,ctx):
 z=subprocess.run([str(native.resolve())],input='\0'.join([name,raw,json.dumps(ctx)]).encode(),capture_output=True,check=True,timeout=25)
 return json.loads(z.stdout)
results=[]
with sync_playwright() as pw,pw.chromium.launch(executable_path=str(chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 with b.new_context(offline=True,service_workers='block',viewport={'width':800,'height':600}) as cx:
  cx.route('**/*',lambda r:r.abort())
  page=cx.new_page()
  for prop,raw,parent,child,font in cases:
   decl=[["#parent","width",f"{parent}px"],["#target","width",f"{child}px"],["#target","font-size",f"{font}px"]]
   page.set_content('<!doctype html><div id=parent><div id=target></div></div>')
   ref=page.evaluate("""([decl, prop,raw])=>{for(const [sel,p,value] of decl)document.querySelector(sel).style.setProperty(p,value);let el=document.querySelector('#target');el.style.setProperty(prop,raw);return getComputedStyle(el).getPropertyValue(prop);}""",[decl,prop,raw])
   assert ref, (prop,raw)
   ctx=dict(viewport_width=800,viewport_height=600,target_parent="parent",target_ancestry=["parent"],ordinary_flow_parent_tag="div",
     setup=[dict(selector=a,property=b,value=c,inline=True) for a,b,c in decl])
   n=native_call(prop,raw,ctx)
   results.append(dict(property=prop,author=raw,setup=decl,expected=ref,native=n,
                       match=n['status']=='valid' and n['computed']==n['computed_roundtrip']==ref))
base=dict(target_parent="parent",target_ancestry=["parent"],ordinary_flow_parent_tag="div",
          setup=[dict(selector="#parent",property="width",value="200px")])
holds=[]
for name,prop,raw,changes in [
 ('no_block_witness','margin','50%',{'ordinary_flow_parent_tag':None}),
 ('no_definite_parent','margin','50%',{'setup':[]}),
 ('parent_percentage','margin','50%',{'setup':[dict(selector="#parent",property="width",value="30%")]}),
 ('explicit_flex_parent','margin','50%',{'setup':base['setup']+[dict(selector="#parent",property="display",value="flex")]}),
 ('inline_target','margin','50%',{'target_tag':'span'}),
 ('automatic_margins','margin','auto',{}),
]:
 result=native_call(prop,raw,{**base,**changes})
 holds.append(dict(case=name,native=result))
 assert result['status']=='unsupported', (name,result)
print(json.dumps(dict(probe=sha(native),chromium=sha(chromium),results=results,holds=holds),indent=2))
assert all(r['match'] for r in results),[r for r in results if not r['match']]
