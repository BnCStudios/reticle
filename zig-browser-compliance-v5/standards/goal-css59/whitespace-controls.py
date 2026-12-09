#!/usr/bin/env python3
"""Owned typography proof, separate from WPT credit."""
from pathlib import Path
import argparse,io,json,hashlib,subprocess,tempfile,base64
from PIL import Image
from playwright.sync_api import sync_playwright

def sha(b):return hashlib.sha256(b).hexdigest()
def main():
 p=argparse.ArgumentParser(description=__doc__)
 for v in ('renderer','chrome','wpt-source','output'):p.add_argument('--'+v,type=Path,required=True)
 a=p.parse_args()
 assert sha(a.chrome.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
 font=a.wpt_source/'fonts/Ahem.ttf';css=a.wpt_source/'fonts/ahem.css'
 assert sha(font.read_bytes())=='b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448'
 pin=sha(a.renderer.read_bytes())
 data=base64.b64encode(font.read_bytes()).decode()
 cases=[
 ('collapse-before-segment','pre-line','width:60px','  A  <span>  B   \n</span>    C \n',[60,40]),
 ('collapsing-soft-wrap','pre-line','width:60px','A    B    C\n\nD',[60,80]),
 ('start-and-final-segment','pre-line','width:60px',' \nA\n   ',[60,40]),
 ('spaces-are-breakable-and-retained','break-spaces','width:60px','A   B',[60,40]),
 ('spaces-occupy-trailing-line','break-spaces','width:60px','A   ',[60,40]),
 ('spaces-survive-blank-lines','break-spaces','width:60px','  A\n\n  B',[60,60]),
 ('pre-wrap-hanging-shifts-sibling','pre-wrap','width:60px','A     B',[60,40]),
 ('pre-wrap-hanging-with-center','pre-wrap','width:60px;text-align:center','A     B',[60,40]),
 ('pre-wrap-hanging-min-content','pre-wrap','width:min-content','AA BB',[40,40]),
 ('pre-wrap-hanging-max-content','pre-wrap','width:max-content','AA BB  ',[140,20]),
 ('break-spaces-min-content','break-spaces','width:min-content','AA BB',[60,40]),
 ('pre-line-min-content','pre-line','width:min-content','A   BB',[40,40]),
 ]
 flags=['snapshot','--viewport','260','170','--certify-static','--standards-body-flow','--recover-static-html','--font-regular','/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf','--wpt-ahem-css',str(css),'--wpt-ahem-font',str(font)]
 rows=[]
 with sync_playwright() as w, tempfile.TemporaryDirectory() as tmp:
  c=w.chromium.launch(executable_path=str(a.chrome),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
  for name,mode,prop,text,expected in cases:
   style='body{margin:0;font:20px/1 Ahem}#text{white-space:'+mode+';'+prop+';color:green;background:#eee}#marker{width:120px;height:6px;background:blue}'
   raw='<div id="text">'+text+'</div><div id="marker"></div>'
   source='<!doctype html><link rel="stylesheet" href="/fonts/ahem.css"><style>'+style+'</style>'+raw
   pg=c.new_page(viewport={'width':260,'height':170},device_scale_factor=1,service_workers='block')
   pg.route('**/*',lambda route:route.abort())
   pg.set_content('<!doctype html><style>@font-face{font-family:Ahem;src:url(data:font/ttf;base64,'+data+')}'+style+'</style>'+raw)
   pg.evaluate('document.fonts.ready')
   assert pg.evaluate('document.fonts.check("20px Ahem")')
   ref=Image.open(io.BytesIO(pg.screenshot())).convert('RGB').tobytes()
   rect=pg.locator('#text').bounding_box()
   pg.close()
   p=subprocess.run([str(a.renderer),*flags],input=source.encode(),capture_output=True,timeout=15)
   result={'name':name,'source_sha256':sha(source.encode()),'chromium_dimensions':[rect['width'],rect['height']],'expected_dimensions':expected}
   if p.returncode!=0:
    result['refusal']=p.stderr.decode(errors='replace')
   else:
    d=Path(tmp);svg=d/'output.svg';img=d/'output.png'
    svg.write_text(json.loads(p.stdout)['svg'])
    im=subprocess.run(['inkscape',str(svg),'--export-filename',str(img)],stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,check=True,timeout=15)
    got=Image.open(img).convert('RGB').tobytes()
    result.update(match=got==ref,native_rgb_sha256=sha(got),chromium_rgb_sha256=sha(ref))
   rows.append(result)
   print(name,result.get('match'),result['chromium_dimensions'],result.get('refusal','')[-120:])
  c.close()
 assert sha(a.renderer.read_bytes())==pin
 a.output.write_text(json.dumps({'renderer_sha256':pin,'results':rows,'wpt_credit':0},indent=2)+'\n')
 if not all(r.get('match') and r['chromium_dimensions']==r['expected_dimensions'] for r in rows):raise SystemExit(1)
if __name__=='__main__':main()
