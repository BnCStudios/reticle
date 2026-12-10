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
base=[str(a.renderer.resolve()),'snapshot','--certify-static','--standards-body-flow','--viewport','180','120']
def frame(extra='',head='',child='',width='60px',fragment=''):
 return f'''<!doctype html><style>body{{margin:0}} #lead{{height:40px;background:#ccc}}
 #bar{{height:32px;display:flex;flex-flow:row nowrap;align-items:center;justify-content:space-between;background:#004060;position:sticky;top:0;z-index:7;{head}}}
 #red{{width:{width};height:20px;background:#f22;flex:0 0 auto;{child}}}
 #blue{{width:45px;height:16px;background:#15b;flex:0 0 auto}}
 #following{{height:70px;background:#a95}} #tail{{height:360px;background:#eee}} {extra}
 </style><div id=lead></div><header id=bar><div id=red></div>{fragment}<div id=blue></div></header><div id=following></div><div id=tail></div>'''
away=':root{--bad:0 8px 16px rgba(255,0,0,.15)} .away{display:none;box-shadow:var(--bad)} #red+.away+#blue{background:#852}'
closed=frame(extra=away,fragment='<div class=away><button type=button>Hidden</button></div>')
cases=[('stack',frame()),('px64',frame(head='justify-content:flex-start;width:179px',width='16.66666667%')),('top-inset',frame(head='top:10px')),('no-sticky',frame(head='position:static')),('negative-z',frame(head='z-index:-1')),('later-sticky',frame(extra='#following{position:sticky;top:0;z-index:8}')),('layered-shadow',frame(head='box-shadow:0 .5rem 1rem rgba(0,0,0,.15)')),('closed-member',closed)]
def run(doc,y,*,unmixed=True):
 cmd=base+(['--fixed-first-frame'] if not unmixed else [])+['--sticky-scroll-snapshot','--scroll',str(y)]
 return subprocess.run(cmd,input=doc.encode(),capture_output=True,timeout=20)
rows=[]
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--hide-scrollbars','--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
 c=b.new_context(viewport={'width':180,'height':120},device_scale_factor=1,java_script_enabled=False,offline=True,service_workers='block')
 page,svg=c.new_page(),c.new_page()
 for name,doc in cases:
  page.set_content(doc)
  for y in [0,30,40,60,125,260]:
   geom=page.evaluate("""y=>{scrollTo(0,y);return {scroll:scrollY, rects:Object.fromEntries(['bar','red','blue','following'].map(id=>{const r=document.getElementById(id).getBoundingClientRect();return [id,[r.x,r.y,r.width,r.height].map(x=>Math.round(x*64))]})),hit:document.elementFromPoint(20,10)?.id};}""",y)
   assert geom['scroll']==y
   assert name=='later-sticky' or geom['rects']['following'][1]+y*64==72*64
   if name=='px64': assert geom['rects']['red'][2]==1909
   if name=='stack' and y>=40: assert [geom['rects'][n][1] for n in ('bar','red','blue')]==[0,384,512]
   got=run(doc,y);assert not got.returncode,(name,y,got.stderr.decode())
   d=json.loads(got.stdout);assert not d['actions']
   svg.set_content('<style>body{margin:0}</style>'+d['svg'])
   stock=Image.open(io.BytesIO(page.screenshot())).convert('RGB')
   native=Image.open(io.BytesIO(svg.screenshot())).convert('RGB')
   delta=ImageChops.difference(stock,native).getbbox()
   assert delta is None,(name,y,delta)
   rows.append(dict(name=name,scroll=y,html=sha(doc.encode()),chromium=sha(stock.tobytes()),native=sha(native.tobytes()),geometry=geom))
 c.close();b.close()
refs=[]
for name,doc,y in [
 ('wrap',frame(head='flex-wrap:wrap'),30),('nested-sticky',frame(child='position:sticky;top:0'),50),
 ('column',frame(head='flex-direction:column'),50),('child-z',frame(child='z-index:42'),50),
 ('scroll-range',frame(),1000),('horizontal-inset',frame(head='left:4px'),50), ('overflow',frame(head='overflow:auto'),40),
 ('mixed-cli',frame(),40),('child-reorder',frame(child='order:1'),50),
 ('closed-now-shown',closed.replace('.away{display:none;','.away{display:block;'),50)]:
 r=run(doc,y,unmixed=name!='mixed-cli')
 assert r.returncode and not r.stdout,(name,r.returncode)
 refs.append(dict(name=name,reason=r.stderr.decode().splitlines()[-1]))
a.output.write_text(json.dumps(dict(pin=pin,native=sha(a.renderer.read_bytes()),rows=rows,refusals=refs),indent=2)+'\n')
print(len(rows),len(refs))
