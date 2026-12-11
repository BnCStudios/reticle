import argparse,json
from pathlib import Path
from hashlib import sha256
from io import BytesIO
from PIL import Image
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser()
p.add_argument('chromium',type=Path)
p.add_argument('source',type=Path)
p.add_argument('out',type=Path)
p.add_argument('matte',choices=['black','white','blue']);a=p.parse_args()
matte={'black':'#000','white':'#fff','blue':'rgb(37,101,173)'}[a.matte]
D=lambda b:sha256(b).hexdigest()
png=a.source.read_bytes()
assert D(png)=='19576844b19b7d7c550b4e85bd1ac90e03e664041939b39051fc925c499a53f5'
assert D(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
url='https://clip-control.invalid/'
info={}
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 c=b.new_context(offline=True,service_workers='block',viewport={'width':1280,'height':540},device_scale_factor=1)
 for mode in ('image','fill','full','inset'):
  for r in (16,):
   page=c.new_page()
   raster="background-image:url('/meta.png');background-repeat:no-repeat;background-position:right center;background-size:60% 100%;image-rendering:auto;"
   fill="background-color:rgb(235,236,240);"
   styles={"image":raster,"solid":"background:white;","fill":fill,"full":fill+raster,
       "inset":fill+raster+"box-shadow:inset 0 0 0 1px rgba(0,0,0,.08);"}
   html=f"""<!doctype html><style>html,body{{margin:0;background:{matte}}}i{{display:block;position:absolute;left:40px;top:.265625px;width:1220px;height:323px;border-radius:{r}px;{styles[mode]}}}</style><i></i>"""
   seen=[]
   def route(req):
    u=req.request.url
    seen.append(u)
    if u==url:req.fulfill(status=200,body=html,headers={'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; img-src 'self'"})
    elif u==url+'meta.png':req.fulfill(status=200,body=png,content_type='image/png')
    else:raise AssertionError(u)
   page.route('**/*',route)
   page.goto(url,wait_until='load')
   rect=page.locator('i').evaluate('(e)=>{const r=e.getBoundingClientRect();return [r.left,r.top,r.width,r.height,getComputedStyle(e).borderRadius]}')
   assert rect==[40,.265625,1220,323,f'{r}px']
   assert seen==([url] if mode in ('solid','fill') else [url,url+'meta.png'])
   screenshot=page.screenshot(animations='disabled',omit_background=True)
   img=Image.open(BytesIO(screenshot)).convert('RGBA')
   for corner,box in {'top-right':(1240,0,1262,22),'bottom-right':(1240,303,1262,325),'top-left':(38,0,60,22),'straight-right':(1256,148,1263,154),'tile-start':(523,148,535,154)}.items():
    cropped=img.crop(box)
    ident=f'{mode}-r{r}-{corner}'
    (a.out/ f'{ident}.rgba').write_bytes(cropped.tobytes())
    info[ident]={'box':box,'width':cropped.width,'height':cropped.height,'sha':D(cropped.tobytes())}
   page.close()
 c.close();b.close()
(a.out/'alpha.json').write_text(json.dumps(info,indent=2)+'\n')
