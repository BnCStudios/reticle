"""Before/after native equality in the lane's already admitted input profiles."""
import hashlib,json,subprocess,sys
from pathlib import Path
o,n=map(Path,sys.argv[1:3])
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
samples={
 'rule':['thin double rgba(80, 5, 20, .7)','currentcolor','dotted','red dashed 1em','repeat(auto, 6px groove light-dark(red, blue)), 2px dashed rgb(2, 3, 4)','repeat(2, 3px solid red), repeat(3, 1px dotted blue)','repeat(auto, red), repeat(auto, blue)','unset','initial','red blue','hidden','0px none transparent'],
 'rule-width':['thin','medium','thick','1em','calc(2px + 1em)','calc(1em - 50px)','repeat(auto, 2px, 1em), 2px','repeat(4, 2px, 5px)','5%','-1px','initial'],
 'rule-style':['solid','none','hidden','repeat(auto, dashed, double), dotted','repeat(2, ridge), groove','not-a-style','initial'],
 'rule-color':['transparent','CurrentColor','RED','light-dark(red, blue)','color-mix(in srgb, currentcolor, red)','repeat(2, rgba(0, 0, 0, .25), red), lime','repeat(auto, yellow), blue','initial','inherit','not-a-color'],
}
ctx=[{},dict(setup=[dict(selector='#target',property='font-size',value='20px'),dict(selector='#target',property='color',value='lime')]),dict(setup=[dict(selector='body',property='color-scheme',value='dark'),dict(selector='body',property='color',value='blue')])]
rows=[]
for prefix in ['','column-','row-']:
 for prop,vs in samples.items():
  for raw in vs:
   for c in ctx:
    payload='\0'.join([prefix+prop,raw,json.dumps(c)]).encode()
    before,after=[subprocess.run([str(b.resolve())],input=payload,capture_output=True,timeout=15,check=True).stdout for b in (o,n)]
    rows.append(dict(property=prefix+prop,raw=raw,context=c,pass_exact=before==after))
print(json.dumps(dict(old=sha(o),new=sha(n),rows=rows),indent=2))
assert len(rows)==360 and all(x['pass_exact'] for x in rows)
