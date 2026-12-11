"""Native raw-output differential for existing one-side color evaluator."""
from pathlib import Path
import argparse,hashlib,json,subprocess
p=argparse.ArgumentParser();p.add_argument('old',type=Path);p.add_argument('new',type=Path);a=p.parse_args()
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
sides=['top','right','bottom','left','block-start','block-end','inline-start','inline-end']
values=['currentcolor','initial','inherit','unset','transparent','red','rgba(6, 56, 106, .7)','color-mix(in srgb, currentcolor, red)','color(display-p3 1 .2 .3)','rgb(from currentcolor r g b)','rgb(300 -5 80 / 50%)','light-dark(red, blue)','not-a-color','var(--unknown)']
contexts=[{},dict(setup=[dict(selector='#target',property='color',value='lime')]),dict(setup=[dict(selector='#target',property='color-scheme',value='dark')])]
rows=[]
for side in sides:
 for raw in values:
  for ctx in contexts:
   prop='border-'+side+'-color'
   data='\0'.join((prop,raw,json.dumps(ctx))).encode()
   one,two=[subprocess.run([str(x.resolve())],input=data,check=True,capture_output=True).stdout for x in (a.old,a.new)]
   rows.append(dict(property=prop,value=raw,context=ctx,baseline=json.loads(one),match=one==two))
print(json.dumps(dict(baseline_sha256=sha(a.old),candidate_sha256=sha(a.new),rows=rows),indent=2))
assert len(rows)==336 and all(row['match'] for row in rows)
