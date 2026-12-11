"""Independent Grid declaration semantics checked with actual Chromium CSSOM."""
from pathlib import Path
from playwright.sync_api import sync_playwright
import hashlib,json,subprocess,sys
n,c=map(Path,sys.argv[1:3]);h=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert h(c)=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
G='grid'
T='grid-template'
base=[('color','blue'),('column-gap','5px')]
cases=[
 (G,'none',base),
 (G,'none / 6px',base),
 (G,'none / auto-flow',base),
 (G,'auto-flow / none',base),
 (G,'dense auto-flow 14px / [a] 15px [b]',base),
 (G,'[a] minmax(4px, 1fr) / dense auto-flow 9px',base),
 (G,'inherit',base),
 (G,'[first] "a b" [middle] "a c" 20px [last] / 40px 50px',base),
 (G,'auto-flow / auto-flow',base),
 (T,'"x y" "y x"',base),
 (T,'[first] "a b" [middle] "a c" 20px [last]',base+[('grid-auto-columns','79px'),('grid-auto-flow','column dense')]),
 (T,'repeat(3, [a] 5px [b]) / minmax(10px, 1fr)',base+[('grid-auto-rows','13px')]),
 (T,'initial',base+[('grid-auto-rows','13px')]),
]
rows=[]
with sync_playwright() as p,p.chromium.launch(executable_path=str(c.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as b:
 with b.new_context(offline=True,service_workers='block') as cx:
  cx.route('**/*',lambda r:r.abort())
  page=cx.new_page()
  for prop,raw,setup in cases:
   names=['grid-template-rows','grid-template-columns','grid-template-areas']
   if prop==G:names+=['grid-auto-rows','grid-auto-columns','grid-auto-flow']
   setup=[dict(property=k,raw=v) for k,v in setup]
   request=dict(property=prop,raw=raw,longhands=names,setup=setup)
   page.set_content('<!doctype html><div id=target></div>')
   oracle=page.evaluate("""q=>{const s=document.querySelector('#target').style;
      for(const x of q.setup)s.setProperty(x.property,x.raw);
      const before_count=s.length, before_text=s.cssText;
      s.setProperty(q.property,q.raw);const set_count=s.length;
      const shorthand=s.getPropertyValue(q.property);
      const values=q.longhands.map(x=>s.getPropertyValue(x));
      for(const x of q.longhands)s.removeProperty(x);
      return {accepted:CSS.supports(q.property,q.raw),shorthand,values,
        before_count,before_text,set_count,after_count:s.length,after_text:s.cssText};}""",request)
   got=json.loads(subprocess.run([str(n.resolve())],input=json.dumps(request).encode(),capture_output=True,check=True,timeout=15).stdout)
   match=all(got[k]==v for k,v in oracle.items())
   rows.append(dict(request=request,oracle=oracle,native=got,match=match))
print(json.dumps(dict(native=h(n),chromium=h(c),results=rows),indent=2))
assert all(x['match'] for x in rows)
