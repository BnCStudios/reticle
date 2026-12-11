import hashlib,json,subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright
D=Path(__file__).parent
C=next(p for p in Path('chromium-reference-local/browsers').rglob('chrome-headless-shell') if p.is_file())
assert hashlib.sha256(C.read_bytes()).hexdigest()=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
ps={
 'negative line within explicit grid':('columns','repeat(auto-fit, [a] 10px) [e]',{'width':'43px','height':'12px'},[{'column_start':'-3'}]),
 'span covers repeated tracks before collapse':('columns','[a] repeat(auto-fit, 9px) [z]',{'width':'46px','height':'33px'},[{'column_start':'2','column_end':'span 3'}]),
 'leading implicit track keeps named boundary':('columns','[l] repeat(auto-fit, 10px) [r]',{'width':'24px','height':'20px'},[{'column_end':'1','width':'36px'}]),
 'trailing implicit stretch after fixed grid':('columns','10px',{'width':'24px','height':'20px'},[{'column_start':'3','width':'11px'}]),
 'real second axis changes sparse occupancy':('rows','repeat(auto-fit, 12px)',{'width':'24px','height':'72px','grid-template-columns':'repeat(2, 10px)'},[{}, {'column_start':'2','row_start':'4'}, {}, {}, {}, {}]),
 'repeat threshold just below next repetition':('rows','repeat(auto-fit, [r] 10px)',{'width':'23px','height':'29px','grid-template-columns':'10px 10px'},[{'row_start':'2'}]),
 'repeat threshold at next repetition':('rows','repeat(auto-fit, [r] 10px)',{'width':'23px','height':'30px','grid-template-columns':'10px 10px'},[{'row_start':'2'}]),
 'two dimensional overlap and spanning':('columns','repeat(auto-fit, 10px)',{'width':'63px','height':'35px','grid-template-rows':'10px 10px 10px'},[{}, {'column_start':'3','column_end':'span 2','row_start':'1','row_end':'3'}, {'column_start':'5','row_start':'3'}, {}]),
}
p_hold={
 'named line placement':'named',
 'named span':'span 2 named',
 'zero line':'0',
}
def simple(d):return '; '.join((('grid-'+k.replace('_','-')) if '_' in k else k)+': '+v for k,v in d.items())
def run_native(prop,value,decls,children):
 ctx={'setup':[{'selector':'#target','property':k,'value':v} for k,v in decls.items()],'positioned_grid_children':children}
 return json.loads(subprocess.check_output([D/'probe'],input=b'\0'.join((prop.encode(),value.encode(),json.dumps(ctx).encode()))))
results={}
with sync_playwright() as owner, owner.chromium.launch(executable_path=str(C.resolve()),chromium_sandbox=True, args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 with b.new_context(offline=True,service_workers='block') as cx:
  page=cx.new_page()
  for name,(axis,value,props,children) in ps.items():
   prop='grid-template-'+axis
   decls={'display':'grid',**props}
   body=''.join(f'<div style="{simple(c)}"></div>' for c in children)
   page.set_content(f'<div id="target" style="{simple(decls)}; {prop}: {value}">{body}</div>')
   expected=page.evaluate('(p)=>getComputedStyle(document.querySelector("#target")).getPropertyValue(p)',prop)
   actual=run_native(prop,value,decls,children)
   results[name]={'native':actual,'reference':expected,'pass':actual['status']=='valid' and actual['computed']==expected}
  for name,line in p_hold.items():
   actual=run_native('grid-template-columns','10px',{'display':'grid','width':'24px'},[{'column_start':line}])
   results[name]={'native':actual,'pass':actual['status']!='valid'}
(D/'controls.json').write_text(json.dumps(results,indent=2)+'\n')
for k,v in results.items():
 if not v['pass']:print(k,v)
assert all(v['pass'] for v in results.values())
print(len(results))
