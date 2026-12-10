"""Verify hidden inline glyphs keep their advance in both engines."""
import argparse,json,re,subprocess
from pathlib import Path
from hashlib import sha256
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(description=__doc__)
for k in ['native','chromium','out']:p.add_argument('--'+k,type=Path,required=True)
a=p.parse_args()
pin=lambda path:sha256(path.read_bytes()).hexdigest()
assert pin(a.chromium)=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
src='<!doctype html><style>p{visibility:hidden;color:red} #ink{visibility:visible;color:green}</style><p>AAAA<span id=ink>BBBB</span>CCCC</p>'
control=src.replace('>AAAA<span','><span')
font=Path('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
assert pin(font)=='89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d'
native=[]
for source in (src,control):
 z=subprocess.run([str(a.native.resolve()),'snapshot','--viewport','320','480','--certify-static','--standards-body-flow','--recover-static-html','--font-regular',str(font)],input=source.encode(),capture_output=True,check=True,timeout=8)
 assert not z.stderr
 frame=json.loads(z.stdout);assert frame['certificate']['document_sha256']==sha256(source.encode()).hexdigest()
 glyphs=re.findall(r'<use data-kind="trusted-glyph" href="#([^"]+)" transform="translate\(([0-9.]+) [0-9.]+\) scale\([^"]+\)" fill="([^"]+)"/>',frame['svg'])
 assert len(glyphs)==4 and all(g[0]=='nt1-66' and g[2]=='#008000' for g in glyphs)
 native.append([float(g[1]) for g in glyphs])
import io
from PIL import Image
chromium=[]
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
 try:
  ctx=b.new_context(java_script_enabled=False,service_workers='block',viewport={'width':320,'height':480})
  ctx.route('**/*',lambda x:x.abort())
  page=ctx.new_page()
  for source in (src,control):
   page.set_content(source,wait_until='load')
   shot=Image.open(io.BytesIO(page.screenshot())).convert('RGB')
   allpx=shot.load()
   red=sum(allpx[x,y][0]>allpx[x,y][1] for y in range(480) for x in range(320))
   green=[(x,y) for y in range(480) for x in range(320) if allpx[x,y][1]>allpx[x,y][0]]
   assert red==0 and green
   chromium.append({'first_green_x':min(x for x,y in green),'green_pixel_count':len(green),'red_pixels':red})
  ctx.close()
 finally:b.close()
assert native[0][0]-native[1][0]>20 and chromium[0]['first_green_x']-chromium[1]['first_green_x']>20
a.out.write_text(json.dumps({'native_sha256':pin(a.native),'chromium_sha256':pin(a.chromium),'source':src,'control':control,'native_visible_glyph_positions':native,'chromium_pixel_checks':chromium,'scope':'Authored independent glyph presence and relative geometry; not cross-engine font-raster equality.'},indent=2)+'\n')
