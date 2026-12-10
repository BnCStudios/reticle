import argparse,hashlib,io,json,subprocess
from pathlib import Path
from PIL import Image,ImageChops
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
for n in ('chromium','renderer','output'):p.add_argument('--'+n,required=True,type=Path)
a=p.parse_args()
def sha(b):return hashlib.sha256(b).hexdigest()
pin='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert sha(a.chromium.read_bytes())==pin
def doc(pads,margins,flow,extra=''):
 l,r=pads;ml,mr=margins
 return f'''<!doctype html><style>body{{margin:0}}
 .parent{{background:#eee;padding:6px {r}px 9px {l}px;border:2px solid #111}}
 .row{{display:flex;flex-flow:{flow};margin-left:{ml}px;margin-right:{mr}px;background:#a52}}
 .red,.blue,.green{{flex:0 0 auto;height:12px}} .red{{width:27%;background:#e11}} .blue{{width:40%;background:#77d}} .green{{width:44%;background:#1d3}}
 .next{{height:40px;background:#ddd}}{extra}
 </style><div class=parent><div class=row><div class=red></div><div class=blue></div><div class=green></div></div></div><div class=next></div>'''
def run(html,w):
 return subprocess.run([str(a.renderer.resolve()),'snapshot','--certify-static','--fixed-first-frame','--standards-body-flow','--viewport',str(w),'125'],input=html.encode(),capture_output=True,timeout=20)
rows=[]
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--hide-scrollbars','--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
 c=b.new_context(device_scale_factor=1,java_script_enabled=False,offline=True,service_workers='block')
 page,svg=c.new_page(),c.new_page()
 for w in [128,224,512]:
  page.set_viewport_size({'width':w,'height':125});svg.set_viewport_size({'width':w,'height':125})
  for name,pads,margins,flow in [('bootstrap',(12,12),(-12,-12),'row wrap'),('asym',(21,17),(-9,-6),'row wrap'),('normal',(9,12),(5,7),'row wrap'),('mixed',(17,14),(-11,3),'row wrap')]:
   html=doc(pads,margins,flow,extra='.red{width:28px}.blue{width:' + ('25%' if name=='bootstrap' else '29px') + '}.green{width:72px}')
   page.set_content(html);geom=page.evaluate("""() => Object.fromEntries(['parent','row','red','blue','green','next'].map(n=>{const r=document.querySelector('.'+n).getBoundingClientRect();return [n,[r.x,r.y,r.width,r.height].map(x=>Math.round(x*64))]}))""")
   assert geom['row'][0]==(2+pads[0]+margins[0])*64
   assert geom['row'][2]==(w-4-sum(pads)-sum(margins))*64
   assert geom['next'][1]==geom['parent'][3]
   got=run(html,w);assert not got.returncode,(name,w,got.stderr.decode())
   frame=json.loads(got.stdout);assert not frame['actions'];svg.set_content('<style>body{margin:0}</style>'+frame['svg'])
   exact=Image.open(io.BytesIO(page.screenshot())).convert('RGB');actual=Image.open(io.BytesIO(svg.screenshot())).convert('RGB'); d=ImageChops.difference(exact,actual).getbbox()
   rows.append(dict(name=name,width=w,geometry=geom,diff=d,native=sha(actual.tobytes()),chromium=sha(exact.tobytes())))
 c.close();b.close()
ref=[]
for label,html in [('beyond-pad',doc((12,12),(-13,-12),'row wrap')),('definite-row-width',doc((12,12),(-12,-12),'row wrap','.row{width:74px}')),('scroll-container-parent',doc((12,12),(-12,-12),'row wrap','.parent{overflow:hidden}')),('negative-top',doc((12,12),(-12,-12),'row wrap','.row{margin-top:-3px}'))]:
 r=run(html,223)
 assert r.returncode and not r.stdout,(label,r.returncode)
 ref.append(dict(name=label,error=r.stderr.decode().splitlines()[-1]))
a.output.write_text(json.dumps(dict(pin=pin,native=sha(a.renderer.read_bytes()),rows=rows,refusals=ref),indent=2)+'\n')
print(len(rows),len(ref),[(r['name'],r['width'],r['diff']) for r in rows if r['diff'] is not None])
assert all(r['diff'] is None for r in rows)
