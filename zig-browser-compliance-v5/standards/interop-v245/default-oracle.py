from hashlib import sha256
from io import BytesIO
from pathlib import Path
import argparse,json
import numpy as np
from PIL import Image
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
p.add_argument('--chromium',type=Path,required=True);p.add_argument('--inputs',type=Path,required=True);p.add_argument('--out',type=Path,required=True)
a=p.parse_args()
def sha(v):return sha256(v).hexdigest()
assert sha(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
pins={'meta-gradient.png':'19576844b19b7d7c550b4e85bd1ac90e03e664041939b39051fc925c499a53f5','meta-gradient-dark.png':'cb156e89c95317463bc768758cc474a09151856bade4821bcc23b3cccdecdea0'}
assets={k:(a.inputs/k).read_bytes() for k in pins};assert {k:sha(v) for k,v in assets.items()}==pins
styles={
 'cover':dict(left=0,top=.265625,w=768,h=516,r=0,position='center',size='cover',tile=(0,-424.4010416666667,768,1365.3333333333333)),
 'percent':dict(left=40,top=.265625,w=1220,h=323,r=16,position='right center',size='60% 100%',tile=(528,.265625,732,323)),
}
result={'scope':'Detached authored ordinary CSS controls with separately pinned official upstream source images. No frozen archive or rendered-site credit.','cases':[]}
def floorround(x):return np.floor(x+.5)
def rgb(img,u,v,phase=None,axis='none',round_final=True):
 h,w,_=img.shape
 u,v=u-.5,v-.5
 x0,y0=np.floor(u).astype(int),np.floor(v).astype(int)
 fx,fy=u-x0,v-y0
 if phase:
  quant = ((lambda f:np.floor(f*phase)/phase) if axis=='floor' else (lambda f:floorround(f*phase)/phase))
  fx,fy=quant(fx),quant(fy)
 x1,y1=np.clip(x0+1,0,w-1),np.clip(y0+1,0,h-1)
 x0,y0=np.clip(x0,0,w-1),np.clip(y0,0,h-1)
 fx,fy=fx[:,None],fy[:,None]
 c=(img[y0,x0]*(1-fx)+img[y0,x1]*fx)*(1-fy)+(img[y1,x0]*(1-fx)+img[y1,x1]*fx)*fy
 return (floorround(c) if round_final else np.floor(c+1e-9)).astype(np.uint8)
with sync_playwright() as play:
 b=play.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 c=b.new_context(offline=True,service_workers='block',viewport={'width':1280,'height':540},device_scale_factor=1)
 for key,style in styles.items():
  for name,data in assets.items():
   source=np.array(Image.open(BytesIO(data)).convert('RGB'))
   for mode in ('auto','pixelated'):
    spec=style
    html=("<!doctype html><style>html,body{margin:0;background:white}i{display:block;position:absolute;"
          "left:%(left)spx;top:%(top)spx;width:%(w)spx;height:%(h)spx;border-radius:%(r)spx;"
          "background-image:url('/meta.png');background-repeat:no-repeat;background-position:%(position)s;background-size:%(size)s;"
          "image-rendering:"+mode+"}</style><i></i>")%spec
    page=c.new_page();seen=[];errors=[];root='https://isolated-background.invalid/'
    def route(r):
     u=r.request.url;seen.append(u)
     if u==root:r.fulfill(status=200,body=html,headers={'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; img-src 'self'"})
     elif u==root+'meta.png':r.fulfill(status=200,body=data,content_type='image/png')
     else:raise RuntimeError(u)
    page.route('**/*',route);page.goto(root,wait_until='load')
    rect=page.locator('i').evaluate('(e)=>{const r=e.getBoundingClientRect();return [r.left,r.top,r.width,r.height, getComputedStyle(e).backgroundSize, getComputedStyle(e).backgroundPosition]}')
    assert seen==[root,root+'meta.png'] and rect[:4]==[spec['left'],spec['top'],spec['w'],spec['h']]
    ref=np.array(Image.open(BytesIO(page.screenshot(animations='disabled'))).convert('RGB'))
    page.close();assert ref.shape==(540,1280,3)
    xlo=18 if key=='cover' else 547;xhi=750 if key=='cover' else 1240
    ylo=18;yhi=(498 if key=='cover' else 305)
    yy,xx=np.mgrid[ylo:yhi:7,xlo:xhi:7];yy,xx=yy.ravel(),xx.ravel()
    lx,ly,tw,th=spec['tile']
    if key=='cover':
     ly=spec['top']+(spec['h']-th)/2
    # Source coordinates under independently resolved CSS geometry; do not infer clipping from reference pixels.
    u,v=(xx+.5-lx)/tw*90,(yy+.5-ly)/th*160
    expected=ref[yy,xx]
    tests={'nearest':source[np.clip(np.floor(v).astype(int),0,159),np.clip(np.floor(u).astype(int),0,89)],
           'linear':rgb(source,u,v),'linear-truncate':rgb(source,u,v,round_final=False)}
    for q in (8,16,32,64,128,256):
     for op in ('floor','round'):
      tests[f'linear-{op}-phase-{q}']=rgb(source,u,v,q,op)
    for yshape,(ys,hs) in {
        'css':(ly,th),'owner-top-snapped':(ly-spec['top'],th),
        'tile-origin-nearest':(round(ly),th),'tile-origin-floor':(np.floor(ly),th),
        'tile-rounded-both':(round(ly),round(th)),
        'tile-floor-origin-rounded-size':(np.floor(ly),round(th)),
        'tile-rounded-edges':(round(ly),round(ly+th)-round(ly)),
        'integer-owner-and-tile-size':((spec['h']-round(th))/2 if key=='cover' else 0,round(th)),
    }.items():
     vy=(yy+.5-ys)/hs*160
     tests[yshape+'-nearest']=source[np.clip(np.floor(vy).astype(int),0,159),np.clip(np.floor(u).astype(int),0,89)]
     tests[yshape+'-linear-floor']=rgb(source,u,vy,round_final=False)
     tests[yshape+'-linear-round']=rgb(source,u,vy)
    ratios={k:int(np.sum(np.all(x==expected,axis=1))) for k,x in tests.items()}
    x,y=(383,258) if key=='cover' else (625,62)
    count=int(len(expected))
    if mode=='auto':
     theme='dark' if '-dark' in name else 'light'
     a.out.with_name(f'{key}-{theme}-auto.rgb').write_bytes(expected.tobytes())
    if mode=='pixelated':
     assert ratios['owner-top-snapped-nearest']==count
     asset_key='dark' if '-dark' in name else 'light'
     a.out.with_name(f'{key}-{asset_key}.rgb').write_bytes(expected.tobytes())

    result['cases'].append(dict(geometry=key,asset=name,image_rendering=mode,count=count,same_pixels=ratios,rect=rect,
         sampled_device_center_rgb=ref[y,x].tolist(),off_clip_white=ref[539,1279].tolist()==[255,255,255],source=sha(data)))
 c.close();b.close()
a.out.write_text(json.dumps(result,indent=2)+'\n')
for r in result['cases']:
 print(r['geometry'],r['asset'],r['image_rendering'],r['sampled_device_center_rgb'],r['count'],sorted(r['same_pixels'].items(),key=lambda x:-x[1])[:3])
