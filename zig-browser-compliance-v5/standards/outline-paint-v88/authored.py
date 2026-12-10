"""Check full native outline frames with stock Chromium and confirm geometry is unchanged."""
from argparse import ArgumentParser
from pathlib import Path
from hashlib import sha256
from tempfile import TemporaryDirectory
from io import BytesIO
import json,subprocess
from PIL import Image
from playwright.sync_api import sync_playwright
p=ArgumentParser(description=__doc__)
for k in ['native','chromium','output']:p.add_argument('--'+k,type=Path,required=True)
a=p.parse_args()
sha=lambda x:sha256(x).hexdigest()
assert sha(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
w,h=320,480
html=lambda body:'<!doctype html><style>body{margin:0;background:#fff}.sample{width:50px;height:22px;margin:12px 0 20px 14px;background:#ace1ff}.parent{margin-left:20px}</style>'+body
box=lambda css:'<div class="sample" style="'+css+'"></div>'
styles={
'stroke-length-and-offset': [
 'outline:solid #c02090', 'outline:rebeccapurple 6px solid', 'outline:solid 5px; color:#065620',
 'outline:solid 5px green;outline-width:-2px', 'outline:solid 20px green;outline-width:0',
 'outline:solid 16px green;outline:none', 'outline:solid 4px blue;outline-offset:9px',
 'outline:solid 6px green;outline-offset:-4px', 'outline:solid 3px #aad300;outline-offset:-11px',
 'outline:solid 5px transparent','font-size:20px;outline:solid .25em red',
],
'cascade':[
 'outline:solid 3px #c02090!important;outline:none',
 'outline:solid 3px red;outline-style:initial',
 'outline:solid 3px red;outline-offset:8px;outline:solid 4px purple',
 'outline-width:thin;outline-color:orange;outline-style:solid',
 'outline-width:thick;outline-color:green;outline-style:solid',
 'outline:solid 6px red;outline-width:1pt',
 'outline:solid 6px red;outline-width:0.01px',
 'outline:solid 6px red;outline-width:2.85px',
 'outline:solid 6px red;outline-offset:0',
],
'double-band-widths':[f'outline:double {n}px green;outline-offset:2px' for n in range(1,11)],
}
docs={k:html(''.join(box(s) for s in rows if s!='outline:solid 3px #aad300;outline-offset:-11px')) for k,rows in styles.items()}
docs['inherited-width-is-computed']=html('<div class="parent" style="font-size:20px;outline:solid .2em green"><div class="sample" style="font-size:40px;outline:inherit;outline-offset:6px"></div></div>')
docs['collapsed-negative-offset']=html('<div style="width:100px;height:100px;margin:25px;background:red;outline:50px solid green;outline-offset:-50px"></div>'+'<div style="width:100px;height:30px;margin:60px;background:red;outline:20px solid navy;outline-offset:-150px"></div>')
docs['viewport-clipping']=html('<div style="margin:0;width:60px;height:20px;background:green;outline:5px solid purple;outline-offset:3px"></div>')
docs['stacked-flow']=html('<div style="width:25px;height:108px;background:pink"></div>'+box('outline:solid 4px green;outline-offset:6px'))
docs['scrolled-outline']=html('<div style="width:25px;height:645px"></div>'+box('outline:solid 4px green;outline-offset:6px')+'<div style="width:25px;height:500px"></div>')
rows=[]
with TemporaryDirectory(prefix='outline-paired-') as d,sync_playwright() as pw:
 d=Path(d)
 browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
 try:
  for name,source in docs.items():
   flags=['snapshot','--viewport',str(w),str(h),'--certify-static','--standards-body-flow','--recover-static-html']
   scroll=500 if name=='scrolled-outline' else 0
   if scroll:
    flags.remove('--recover-static-html')
    flags+=['--sticky-scroll-snapshot','--scroll',str(scroll)]
   proc=subprocess.run([str(a.native.resolve()),*flags],input=source.encode(),capture_output=True,timeout=16)
   row=dict(name=name,source=source,source_sha256=sha(source.encode()),scroll_y=scroll)
   rows.append(row)
   if proc.returncode or proc.stderr:
    row['native_error']=proc.stderr.decode();continue
   native=json.loads(proc.stdout)
   assert native['certificate']['document_sha256']==row['source_sha256']
   svg=native['svg']
   assert '<!' not in svg and 'javascript:' not in svg and 'url(http' not in svg
   f=d/'native.svg';f.write_text(svg);o=d/'native.png'
   subprocess.run(['/usr/bin/inkscape',str(f),'--export-area-page',f'--export-width={w}',f'--export-height={h}',f'--export-filename={o}'],check=True,capture_output=True,timeout=16)
   ni=Image.open(o).convert('RGB')
   ctx=browser.new_context(java_script_enabled=False,service_workers='block',viewport={'width':w,'height':h})
   try:
    ctx.route('**/*',lambda route:route.abort())
    page=ctx.new_page();page.set_content(source,wait_until='load')
    if scroll:
     page.evaluate('(value) => window.scrollTo(0,value)',scroll)
     assert page.evaluate('window.scrollY')==scroll
    ci=Image.open(BytesIO(page.screenshot())).convert('RGB')
   finally:ctx.close()
   px=ni.tobytes(); py=ci.tobytes()
   data=[i//3 for i in range(0,len(px),3) if px[i:i+3]!=py[i:i+3]]
   row.update(match=not data,zig_sha256=sha(px),chromium_sha256=sha(py),different_pixels=len(data),first_diff=(None if not data else [data[0]%w,data[0]//w]))
   if data:
    ni.save(a.output.parent/(name+'-native.png'));ci.save(a.output.parent/(name+'-chromium.png'))
 finally:browser.close()
out=dict(native_sha256=sha(a.native.read_bytes()),chromium_sha256=sha(a.chromium.read_bytes()),rows=rows,matched=sum(r.get('match',False) for r in rows))
a.output.write_text(json.dumps(out,indent=2)+'\n')
print(out['matched'],'/',len(rows))
for r in rows:
 if not r.get('match'):print(r['name'],r.get('native_error'),r.get('different_pixels'),r.get('first_diff'))
