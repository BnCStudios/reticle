import argparse,hashlib,json
from io import BytesIO
import numpy as np
from PIL import Image
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser();p.add_argument('--chromium',required=True);p.add_argument('--out',required=True);a=p.parse_args()
with open(a.chromium,'rb') as executable:
 assert hashlib.sha256(executable.read()).hexdigest()=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
raw=np.array([[[250,1,84],[61,155,201],[175,16,98]],[[12,230,192],[210,37,0],[6,85,253]],[[160,76,213],[3,200,64],[245,30,110]]],dtype=np.uint8)
buf=BytesIO();Image.fromarray(raw).save(buf,format='PNG');body=buf.getvalue()
box_shapes=[(4.0,5.0,129,127),(4.375,5.265625,130.25,128.5),(4.625,5.625,129,127)]
report=[]
floor=lambda v:np.floor(v+1e-9)
with sync_playwright() as pl:
 b=pl.chromium.launch(executable_path=a.chromium,chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 with b.new_context(offline=True,java_script_enabled=False,service_workers='block',viewport={'width':144,'height':144}) as con:
  for l,t,w,h in box_shapes:
   html=f'<style>body{{margin:0}}i{{display:block;position:absolute;left:{l}px;top:{t}px;width:{w}px;height:{h}px;background:url(/source.png) no-repeat 0 0 / 100% 100%}}</style><i></i>'
   log=[]
   here='https://rgb-default-control.invalid/'
   def route(r):
    u=r.request.url;log.append(u)
    if u==here:r.fulfill(status=200,content_type='text/html',body=html)
    elif u==here+'source.png':r.fulfill(status=200,content_type='image/png',body=body)
    else:raise RuntimeError(u)
   pg=con.new_page();pg.route('**/*',route);pg.goto(here)
   img=np.array(Image.open(BytesIO(pg.screenshot())).convert('RGB'));pg.close()
   assert log==[here,here+'source.png']
   # Avoid both CSS edge clipping and source clamping. This high contrast
   # control diagnoses the default interpolation kernel, not site paint.
   yy,xx=np.mgrid[30:105,30:105];yy,xx=yy.ravel(),xx.ravel();ref=img[yy,xx]
   candidates={}
   for gn,(x,y,ww,hh) in {'exact':(l,t,w,h),'rounded-size':(round(l),round(t),round(w),round(h)),'rounded-edges':(round(l),round(t),round(l+w)-round(l),round(t+h)-round(t))}.items():
    u=(xx+.5-x)/ww*3-.5;v=(yy+.5-y)/hh*3-.5
    X,Y=np.floor(u).astype(int),np.floor(v).astype(int)
    dx,dy=u-X,v-Y
    A=raw[Y,X].astype(float);B=raw[Y,X+1].astype(float);C=raw[Y+1,X].astype(float);D=raw[Y+1,X+1].astype(float)
    for shift in (None,4,5,6,7,8,9,10,12,16):
     for phase in (['exact'] if shift is None else ['floor','round']):
      f,g=dx,dy
      if shift is not None:
       n=2**shift;q=np.floor if phase=='floor' else lambda x:np.floor(x+.5)
       f,g=q(f*n)/n,q(g*n)/n
      f=f[:,None];g=g[:,None]
      L=A*(1-f)+B*f; R=C*(1-f)+D*f
      opts={'floor':floor(L*(1-g)+R*g),'round':floor(L*(1-g)+R*g+.5),
            'floor-each':floor(floor(L)*(1-g)+floor(R)*g),
            'round-each':floor(floor(L+.5)*(1-g)+floor(R+.5)*g+.5)}
      for k,guess in opts.items():candidates[f'{gn}/{shift}/{phase}/{k}']=int(np.sum(np.all(ref==guess,axis=1)))
   winners=sorted(candidates.items(),key=lambda x:-x[1])[:12]
   report.append(dict(box=[l,t,w,h],samples=len(ref),candidate_top=winners,rgb_sha256=hashlib.sha256(ref.tobytes()).hexdigest()))
 b.close()
with open(a.out,'w') as f: json.dump({'scope':'authored high-contrast interpolation control without device edge and clamp; no production or page claim','cases':report},f,indent=2)
for row in report:print(row['box'],row['samples'],row['candidate_top'][:5])
