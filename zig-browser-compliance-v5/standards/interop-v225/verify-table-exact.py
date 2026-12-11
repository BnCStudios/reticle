import hashlib,io,json,subprocess,sys
from pathlib import Path
from PIL import Image,ImageChops
from playwright.sync_api import sync_playwright
w,R,ch=map(Path,sys.argv[1:4])
probe='--probe' in sys.argv[4:]
ch=ch.resolve()
sha=lambda x:hashlib.sha256(x).hexdigest()
assert sha(ch.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
chosen=[
 ('css/CSS2/linebox/vertical-align-121.xht','css/CSS2/linebox/vertical-align-121-ref.xht'),
]
native_flags=['snapshot','--certify-static','--standards-body-flow','--font-regular','/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf','--font-bold','/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf']
out={'native':sha(R.read_bytes()),'pairs':{}}
def diff(a,b):return ImageChops.difference(a,b).getbbox()
def img(q):return Image.open(io.BytesIO(q.screenshot())).convert('RGB')
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(ch),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 for test,ref in chosen:
  r={'ref':ref,'source_sha':{},'dimensions':{}}
  for width,height in [(800,600),(641,417)]:
   q=b.new_page(viewport={'width':width,'height':height}, device_scale_factor=1,java_script_enabled=True)
   def route(x):
    name=x.request.url.removeprefix('https://wpt.invalid/')
    if name in ('fonts/ahem.css','fonts/Ahem.ttf'):
     x.fulfill(status=200,content_type='text/css' if name.endswith('.css') else 'font/ttf',body=(w/name).read_bytes())
     return
    if name not in (test,ref):x.abort();return
    x.fulfill(status=200,content_type='application/xhtml+xml' if name.endswith('.xht') else 'text/html',body=(w/name).read_bytes())
   q.route('**/*',route)
   chromium=[];zig=[];trace=[];native_outcomes=[]
   for file in (test,ref):
    raw=(w/file).read_bytes();r['source_sha'][file]=sha(raw)
    q.goto('https://wpt.invalid/'+file,wait_until='load')
    chromium.append(img(q))
    ahem=['--wpt-ahem-css',str(w/'fonts/ahem.css'),'--wpt-ahem-font',str(w/'fonts/Ahem.ttf')] if b'/fonts/ahem.css' in raw else []
    q.evaluate('document.fonts.ready')
    chromium[-1]=img(q)
    proc=subprocess.run([str(R),*native_flags,*ahem,('--static-xhtml' if file.endswith('.xht') else '--recover-static-html'),'--viewport',str(width),str(height)],input=raw,capture_output=True,timeout=20)
    native_outcomes.append({'exit':proc.returncode,'bytes':len(proc.stdout),'last_diag':proc.stderr.decode().splitlines()[-1] if proc.stderr else None})
    if proc.returncode and probe:continue
    assert proc.returncode==0,(file,proc.stderr)
    j=json.loads(proc.stdout); trace.append(j.get('certificate'))
    q.goto('about:blank')
    q.set_content('<!doctype html><style>body{margin:0}</style>'+j['svg'])
    zig.append(img(q))
   r['dimensions'][str(width)]={'native_diff_bbox':diff(*zig) if len(zig)==2 else None,'native_outcomes':native_outcomes,'chromium_diff_bbox':diff(*chromium),
    'cross_diff_bbox':diff(zig[0],chromium[0]) if len(zig)==2 else None,'native_sha':[sha(x.tobytes()) for x in zig],
    'chromium_sha':[sha(x.tobytes()) for x in chromium],'certificates':trace}
   if not probe: assert diff(*chromium) is None,(test,width,'Chromium mismatch')
   if not probe: assert diff(*zig) is None,(test,width,'native mismatch')
   q.close()
  out['pairs'][test]=r
 b.close()
print(json.dumps(out,indent=2))
