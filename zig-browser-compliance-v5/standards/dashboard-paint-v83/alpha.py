from playwright.sync_api import sync_playwright
from PIL import Image
from io import BytesIO
import itertools,sys
sources=[0,1,17,127,128,204,254,255]
backs=[0,1,16,50,127,128,166,220,254,255]
alphas=[.005,.01,.05,.1,.15,.25,.3333333,.5,.84,.95,.995]
sets=list(itertools.product(sources,backs,alphas))
with sync_playwright() as w:
 b=w.chromium.launch(executable_path=sys.argv[1],headless=True,chromium_sandbox=True)
 pg=b.new_page(viewport={'width':80,'height':len(alphas)*5})
 pg.set_content('<style>body{display:grid;grid-template-columns:repeat(80,1px);margin:0}b{height:5px}</style>'+''.join(f'<b style="background:rgb({d} {d} {d});box-shadow:inset 0 0 0 9999px rgba({s},{s},{s},{a})"></b>' for s,d,a in sets))
 im=Image.open(BytesIO(pg.screenshot())).convert('RGB')
 results=[]
 for i,(s,d,a) in enumerate(sets):
  t=im.getpixel((i%80,i//80*5+2))[0]
  results.append((s,d,a,t))
cases=[
 ('float',lambda s,d,a: round(s*a+d*(1-a))),
 ('a255',lambda s,d,a: round(s*round(a*255)/255+d*(255-round(a*255))/255)),
 ('SkiaPremul255Round',lambda s,d,a: round(s*round(a*255)/255)+((d*(256-round(a*255)))>>8)),
 ('SkiaPremul255Floor',lambda s,d,a: (s*round(a*255))//255+((d*(256-round(a*255)))>>8)),
 ('SkiaPremul255Round255',lambda s,d,a: round(s*round(a*255)/255)+((d*(255-round(a*255)))>>8)),
 ('SkiaPremul255RoundBoth',lambda s,d,a: round(s*round(a*255)/255)+round(d*(255-round(a*255))/255)),
]
for name,f in cases:
 err=[(s,d,a,t,f(s,d,a)) for s,d,a,t in results if f(s,d,a)!=t]
 print(name,len(err),'/',len(results), err[:6])
print('examples', [r for r in results if r[:2] in {(0,255),(0,220),(255,0),(1,0)}])
