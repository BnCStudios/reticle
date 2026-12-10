import argparse,hashlib,io,json,subprocess
from pathlib import Path
from PIL import Image,ImageChops
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
for n in ('chromium','native'):p.add_argument('--'+n,type=Path,required=True)
a=p.parse_args();sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert sha(a.chromium)=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
template="""<!doctype html><style>html,body{margin:0}div{margin:5px 7px;width:40px;height:HEIGHTpx;box-sizing:border-box;RULE}</style><div></div>"""
long="background-image:repeating-linear-gradient(315deg,red 0,red 1px,transparent 0,transparent 50%);background-size:10px 10px"
exact="--p:color-mix(in oklab,lab(1.90334% .278696 -5.48866) 5%,transparent);background-image:repeating-linear-gradient(315deg,var(--p) 0,var(--p) 1px,transparent 0,transparent 50%);background-size:10px 10px"
cmd=[str(a.native.resolve()),'snapshot','--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','80','90']
cases=[
 ('fixed-viewport-origin',35,long+';background-attachment:fixed'),
 ('fixed-percentage',35,long+';background-attachment:fixed;background-position:50% 30%'),
 ('fixed-border-clip',35,long+';border-inline:1px solid black;border-block:2px solid black;background-attachment:fixed'),
 ('fixed-original-rail-height',2490,exact+';background-attachment:fixed'),
 ('reset-background-shorthand',35,'background-attachment:fixed;background:white;'+long),
 ('scroll-origin-retained',35,long+';background-position:-2px 3px'),
]
out=[]
with sync_playwright() as play:
 b=play.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 c=b.new_context(offline=True,java_script_enabled=False,viewport={'width':80,'height':90},device_scale_factor=1)
 g=c.new_page()
 for case,height,rule in cases:
  doc=template.replace('HEIGHT',str(height)).replace('RULE',rule)
  proc=subprocess.run(cmd,input=doc.encode(),capture_output=True,timeout=15)
  assert proc.returncode==0,(case,proc.stderr)
  svg=json.loads(proc.stdout)['svg']
  assert svg.count('data-kind="repeating-diagonal"')==1
  g.set_content(doc);ref=Image.open(io.BytesIO(g.screenshot())).convert('RGB')
  value=g.evaluate("()=>getComputedStyle(document.querySelector('div')).backgroundAttachment")
  assert value==('scroll' if case in ('reset-background-shorthand','scroll-origin-retained') else 'fixed')
  g.set_content('<!doctype html><style>body{margin:0}svg{display:block}</style>'+svg);zig=Image.open(io.BytesIO(g.screenshot())).convert('RGB')
  diff=ImageChops.difference(zig,ref); values=diff.get_flattened_data();worst=max(map(max,values))
  assert worst<=1,(case,worst,diff.getbbox())
  out.append(dict(case=case, attachment=value, height=height, different=sum(any(p) for p in values), worst_channel=worst, diff_box=diff.getbbox(), native_length=len(proc.stdout)))
 # Independent Chromium oracle for nonzero first stop, duplicate ordered
 # positions and 4px period not merely 20px tile repetition.
 g.set_content("""<!doctype html><style>html,body{margin:0}
 div{width:20px;height:5px;background-size:20px 5px;
 background-image:repeating-linear-gradient(90deg,red 2.5px,blue 2.5px,blue 3.5px,transparent 3.5px,transparent 6.5px)}</style><div></div>""")
 ref=Image.open(io.BytesIO(g.screenshot())).convert('RGB')
 shades=[ref.getpixel((x,0)) for x in range(20)]
 assert shades[:4]==shades[4:8]==shades[8:12],shades
 assert (255,0,0) not in shades and (0,0,255) in shades, shades
 out.append(dict(case='nonzero-start-repeat-oracle',chromium_first_12=shades[:12],period_px=4))
 b.close()
for case,doc in [
 ('local',template.replace('HEIGHT','35').replace('RULE',long+';background-attachment:local')),
 ('transformed-ancestor',template.replace('HEIGHT','35').replace('RULE',long+';background-attachment:fixed').replace('<div></div>','<main style="transform:translateX(0px)"><div></div></main>')),
 ('unknown-stop-order',template.replace('HEIGHT','35').replace('RULE',long.replace('red 0,red 1px,transparent 0,transparent 50%','red 2.5px,blue 2.5px,blue 3.5px,transparent 3.5px,transparent 6.5px'))),
]:
 proc=subprocess.run(cmd,input=doc.encode(),capture_output=True,timeout=15)
 assert proc.returncode and not proc.stdout,(case,proc.returncode,proc.stdout[:500])
 out.append(dict(case=case,exit=proc.returncode,diagnostics=proc.stderr.decode().strip()))
print(json.dumps(dict(chromium_sha256=sha(a.chromium),native_sha256=sha(a.native),cases=out),indent=2))
