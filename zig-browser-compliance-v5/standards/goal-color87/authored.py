"""Paired authored HSL and color-scheme guards through full native SDR paint."""
from argparse import ArgumentParser
from hashlib import sha256
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
import json,subprocess
from PIL import Image
from playwright.sync_api import sync_playwright
q=ArgumentParser(description=__doc__)
for field in ('native','chromium','output'):q.add_argument('--'+field,type=Path,required=True)
a=q.parse_args()
digest=lambda data:sha256(data).hexdigest()
assert digest(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
def html(body):
 return '<!doctype html><meta charset="utf-8"><style>body{background:#fff;margin:0}.sample{width:32px;height:12px}</style>'+body
def box(markup,content=''):
 return '<div class="sample" style="'+markup+'">'+content+'</div>'
families={}
vals=[('0','120','30'),('0','200','30'),('25','130','60'),('60','117','60'),('90','150','42'),('120','140','50'),('120','150','35'),('140','130','58'),('180','150','53'),('210','125','40'),('240','160','49'),('275','200','31'),('300','125','70'),('330','170','32'),('370','114','40'),('-30','140','45')]
for raw in ['legacy','modern']:
 cases=[dict(id=f'{raw}-{h}-{s}-{l}',markup='background-color:'+ (f'hsl({h}deg, {s}%, {l}%)' if raw=='legacy' else f'hsl({h} {s} {l}% / 100%)')) for h,s,l in vals]
 families[raw]=(html(''.join(box(x['markup']) for x in cases)),[dict(id=x['id'],x=10,y=12*i+4) for i,x in enumerate(cases)])
fixtures=[
 ('explicit-light','color-scheme:light;background:light-dark(olive,rebeccapurple)',None),
 ('explicit-dark','color-scheme:dark;background:light-dark(olive,rebeccapurple)',None),
 ('dormant-context','color-scheme:light;background:light-dark(lime,currentColor)',None),
 ('current-light','color:rebeccapurple;color-scheme:light;background:light-dark(currentColor,olive)',None),
 ('current-dark','color:rebeccapurple;color-scheme:dark;background:light-dark(olive,currentColor)',None),
 ('nested-dark','color-scheme:dark;background:light-dark(olive,light-dark(red,rebeccapurple))',None),
 ('unmatched-invalid-branch','color-scheme:light;background:olive;background:light-dark(rebeccapurple,notacolor)',None),
 ('foreground-before-background','color:light-dark(rebeccapurple,olive);color-scheme:dark;background:currentColor',None),
 ('foreground-current-is-inherited',None,box('color:rebeccapurple;color-scheme:dark',box('color:light-dark(olive,currentColor);background:currentColor'))),
 ('inherited-old-selection',None,box('color-scheme:light;background:light-dark(olive,rebeccapurple)',box('color-scheme:dark;background-color:inherit'))),
 ('inherited-foreground-selection',None,box('color-scheme:light;color:light-dark(olive,rebeccapurple)',box('color-scheme:dark;background:currentColor'))),
 ('scheme-after-value','background:light-dark(olive,rebeccapurple);color-scheme:dark',None),
]
families['scheme']=(html(''.join(s if s is not None else box(x) for _,x,s in fixtures)),[dict(id=i,x=10,y=12*n+4) for n,(i,_,_) in enumerate(fixtures)])
results=[];frames=[]
with TemporaryDirectory(prefix='color-authored-') as d,sync_playwright() as pw:
 d=Path(d)
 browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
 try:
  for name,(source,probes) in families.items():
   vp=dict(width=96,height=220)
   flags=['snapshot','--certify-static','--standards-body-flow','--recover-static-html','--viewport',str(vp['width']),str(vp['height'])]
   n=subprocess.run([str(a.native),*flags],input=source.encode(),capture_output=True,timeout=10)
   if n.returncode or n.stderr:
    frames.append(dict(name=name,native_error=n.stderr.decode(),source_sha256=digest(source.encode()),source=source));continue
   frame=json.loads(n.stdout); assert frame['certificate']['document_sha256']==digest(source.encode())
   svg=frame['svg'];assert '<!' not in svg and 'javascript:' not in svg and 'url(http' not in svg
   s=d/'frame.svg';s.write_text(svg)
   f=d/'frame.png'
   subprocess.run(['/usr/bin/inkscape',str(s),'--export-area-page',f'--export-width={vp["width"]}',f'--export-height={vp["height"]}',f'--export-filename={f}'],check=True,capture_output=True,timeout=15)
   ref=browser.new_context(java_script_enabled=False,service_workers='block',viewport=vp)
   try:
    ref.route('**/*',lambda route:route.abort())
    page=ref.new_page(); page.set_content(source,wait_until='load')
    px=Image.open(BytesIO(page.screenshot())).convert('RGB')
   finally:ref.close()
   nx=Image.open(f).convert('RGB')
   raw=nx.tobytes(); gold=px.tobytes()
   frames.append(dict(name=name,source_sha256=digest(source.encode()),source=source,zig_rgb_sha256=digest(raw),chromium_rgb_sha256=digest(gold),full_rgb_equal=raw==gold))
   for probe in probes:
    at=(probe['x'],probe['y']);x,y=nx.getpixel(at),px.getpixel(at)
    results.append(dict(**probe,native=list(x),chromium=list(y),exact=x==y,max_channel_delta=max(abs(m-n) for m,n in zip(x,y,strict=True))))
 finally:browser.close()
out=dict(authored_cases=len(results),matched_cases=sum(r['exact'] for r in results),frames=frames,results=results,native_sha256=digest(a.native.read_bytes()),chromium_sha256=digest(a.chromium.read_bytes()))
a.output.write_text(json.dumps(out,indent=2)+'\n')
print('authored colors',len(results),'matching',out['matched_cases'],'full frames',sum(x.get('full_rgb_equal',False) for x in frames),'/',len(frames))
for r in results:
 if not r['exact']:print('different',r)
for r in frames:
 if 'native_error' in r:print('refused',r['name'],r['native_error'])
