import argparse,hashlib,io,json,subprocess
from pathlib import Path
from PIL import Image,ImageChops
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
for n in ('chromium','renderer','output','ahem-font','ahem-css'):p.add_argument('--'+n,required=True,type=Path)
a=p.parse_args()
def sha(b):return hashlib.sha256(b).hexdigest()
pin='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert sha(a.chromium.read_bytes())==pin
def doc(width=80,row='',host='',panel='',content='',children='',suffix='',group=''):
 inner=content or '<div class=first></div><div class=second></div>'
 outer=f'<div class=primary><div class=panel>{inner}</div>{children}</div>'
 return f'''<!doctype html><style>body{{margin:0}}
 .row{{display:flex;align-items:stretch;gap:4px;background:#b74;{row}}}
 .primary{{flex:0 0 auto;width:{width}px;padding:3px 4px 5px 6px;border:2px solid #932;background:#dcc;{host}}}
 .aside{{flex:0 0 auto;width:50px;height:15px;background:#087}}
 .panel{{background:#ce8;{panel}}}
 .first{{height:17px;margin:5px 0 7px;background:#d42}}
 .second{{height:11px;margin:3px 0 9px;background:#25b}}
 .footer{{height:25px;background:#edb}} {suffix}
 </style>{group}<div class=row>{outer}<div class=aside></div></div><div class=footer></div>'''
def run(html,w,h,*,font=False):
 cmd=[str(a.renderer.resolve()),'snapshot','--certify-static','--fixed-first-frame','--standards-body-flow','--viewport',str(w),str(h)]
 if font: cmd.remove('--fixed-first-frame'); cmd += ['--font-regular','/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf','--wpt-ahem-css',str(a.ahem_css.resolve()),'--wpt-ahem-font',str(a.ahem_font.resolve())]
 return subprocess.run(cmd,input=html.encode(),capture_output=True,timeout=30)
rows=[]
cases=[('margin-siblings',doc(),False),('different-content-basis',doc(width=106,suffix='.first{width:50%}.second{width:35px}'),False),
 ('isolated-second-context',doc(suffix='.aside{height:77px}'),False),
 ('wrap-following-flex-item',doc(width=133,row='flex-wrap:wrap'),False),
 ('outer-cross-center',doc(row='align-items:center;height:111px'),False),
 ('box-sizing',doc(width=94,host='box-sizing:border-box'),False),
 ('direct-block-siblings',doc(children='<div class=card></div>',suffix='.card{height:7px;background:#603;margin-top:3px}'),False),
 ('trimmed-hidden-child',doc(content='<div class=first></div><div class=secret><button>Hidden</button></div><div class=second></div>',suffix='.secret{display:none}.first+.secret+.second{background:#435}'),False)]
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--hide-scrollbars','--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
 c=b.new_context(viewport={'width':180,'height':160},device_scale_factor=1,java_script_enabled=False,offline=True,service_workers='block')
 html_bytes=b''
 def route(r):
  if r.request.url=='https://fixture.invalid/doc': return r.fulfill(status=200,body=html_bytes,content_type='text/html')
  if r.request.url=='https://fixture.invalid/fonts/ahem.css': return r.fulfill(status=200,body=a.ahem_css.read_bytes(),content_type='text/css')
  if r.request.url=='https://fixture.invalid/fonts/Ahem.ttf': return r.fulfill(status=200,body=a.ahem_font.read_bytes(),content_type='font/ttf')
  r.abort()
 c.route('**/*',route)
 page,svg=c.new_page(),c.new_page()
 inline=doc(content='<div class=first>AB <span>C</span><br>DEF</div><div class=second></div>',suffix='.first{height:auto;font-family:Ahem;font-size:16px;line-height:20px;color:white}').replace('<style>','<link rel=stylesheet href=/fonts/ahem.css><style>',1)
 cases.append(('inline-height',inline,True))
 for w in (180,251,390):
  for name,source,fonts in cases:
   page.set_viewport_size({'width':w,'height':160});svg.set_viewport_size({'width':w,'height':160})
   if fonts:
    html_bytes=source.encode();page.goto('https://fixture.invalid/doc',wait_until='load');page.evaluate('()=>document.fonts.ready')
   else: page.set_content(source)
   expected=Image.open(io.BytesIO(page.screenshot())).convert('RGB')
   info=page.evaluate("""()=>Object.fromEntries(['row','primary','panel','first','second','aside','footer'].map(k=>{const r=document.querySelector('.'+k).getBoundingClientRect();return [k,[r.x,r.y,r.width,r.height].map(x=>Math.round(x*64))]}))""")
   got=run(source,w,160,font=fonts)
   if got.returncode:
    print('refused',name,w,got.stderr.decode(),flush=True); raise SystemExit(1)
   snap=json.loads(got.stdout); assert not snap['actions']
   svg.set_content('<style>body{margin:0}</style>'+snap['svg'])
   native=Image.open(io.BytesIO(svg.screenshot())).convert('RGB')
   difference=ImageChops.difference(expected,native).getbbox()
   rows.append(dict(name=name,width=w,geometry=info,html=sha(source.encode()),expected=sha(expected.tobytes()),actual=sha(native.tobytes()),difference=difference))
   print(name,w,difference,flush=True)
 c.close();b.close()
refs=[]
for name,source in [
 ('unproved-flex-basis',doc(host='flex-basis:75px;')),('shrinking-item',doc(host='flex-shrink:1')),
 ('fractional-distinct-width',doc(host='width:90.5px')),
 ('explicit-short-host',doc(host='height:1px')),('nested-grid',doc(panel='display:grid')),
 ('overflow-clip',doc(panel='overflow:hidden')),('positioned-sibling',doc(panel='position:absolute')),
 ('inline-action-descendant',doc(content='<button type=button>Active</button>')),
 ('fractional-vertical-ink',doc(row='align-items:center;height:110px')),
]:
 r=run(source,180,160)
 assert r.returncode and not r.stdout,(name,r.returncode)
 refs.append(dict(name=name,error=r.stderr.decode().splitlines()[-1]))
a.output.write_text(json.dumps(dict(pin=pin,native=sha(a.renderer.read_bytes()),rows=rows,refusals=refs),indent=2)+'\n')
assert all(x['difference'] is None for x in rows)
