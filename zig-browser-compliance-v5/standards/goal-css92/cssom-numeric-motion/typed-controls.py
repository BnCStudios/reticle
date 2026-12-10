"""Authored Typed OM conversion and mutation heldouts; no original credit."""
from pathlib import Path
import argparse,subprocess,hashlib,json,math
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
for k in ('native','chromium','output'):p.add_argument('--'+k,type=Path,required=True)
a=p.parse_args()
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
pin='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert sha(a.chromium)==pin
data=[]
with sync_playwright() as w:
 b=w.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--no-first-run','--host-resolver-rules=MAP * ~NOTFOUND'])
 page=b.new_page();page.route('**/*',lambda r:r.abort())
 page.set_content('<!doctype html><title>bounded typed holds</title>')
 for unit,v,to,assign in [
  ('PX',9,'px',3.14),('Q',1.25,None,None),('Hz',1.25,None,None),('kHz',1.25,None,None),
  ('kHz',1.25,'hz',None),('cm',1,'px',None),('in',1,'cm',None),('mm',25.4,'in',None),
  ('pc',1,'pt',None),('pt',1,'px',None),('q',4,'mm',None),('turn',.5,'deg',None),
  ('rad',1,'deg',None),('deg',90,'rad',None),('grad',200,'deg',None),
  ('s',1.25,'ms',None),('ms',1500,'s',None),('dpi',192,'dppx',None),('dppx',1,'dpcm',None),
  ('px',1,'s',None),('px',1,'em',None),('em',1,'em',None),('px',1,'lemon',None),
  ('percent',20,'number',None),('number',-2,None,None),('px',-0.,None,None),
 ]:
  query=dict(mode='unit',unit=unit,value=v,to=to,assign=assign)
  stock=page.evaluate('''r=>{try{let o=new CSSUnitValue(r.value,r.unit);if(r.assign!==null)o.value=r.assign;if(r.to!==null)o=o.to(r.to);
    return {fault:null,unit:o.unit,value:o.value,serialized:o.toString()}}catch(e){return {fault:e.name}}}''',query)
  native=json.loads(subprocess.run([str(a.native.resolve())],input=json.dumps(query).encode(),capture_output=True,check=True,timeout=8).stdout)
  same=native['fault']==stock['fault']
  if same and stock['fault'] is None:
   same=native['unit']==stock['unit'] and math.isclose(native['value'],stock['value'],rel_tol=1e-6,abs_tol=1e-9)
   if to is None:same=same and native['serialized']==stock['serialized']
  data.append(dict(query=query,stock=stock,native=native,match=same))
 b.close()
a.output.write_text(json.dumps(dict(chromium_sha256=pin,native_sha256=sha(a.native),data=data),sort_keys=True,indent=2)+'\n')
print(sum(x['match'] for x in data),len(data))
for x in data:
 if not x['match']:print(x)
assert all(x['match'] for x in data)
