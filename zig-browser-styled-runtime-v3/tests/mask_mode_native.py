"""Compare admitted mask-mode values through the shipping snapshot CLI."""
from pathlib import Path
from PIL import Image
from io import BytesIO
from playwright.sync_api import sync_playwright
import argparse,hashlib,json,subprocess
p=argparse.ArgumentParser()
p.add_argument('--renderer', type=Path, required=True)
p.add_argument('--chromium', type=Path, required=True)
p.add_argument('--output', type=Path, required=True)
args=p.parse_args()
SHA=lambda b:hashlib.sha256(b).hexdigest()
chrome=args.chromium
assert SHA(chrome.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
cases=[
 ('default','','','match-source','luminance'),
 ('alpha','rect[mask]{mask-mode:alpha}','','alpha','luminance'),
 ('luminance','mask{mask-type:alpha}rect[mask]{mask-mode:luminance}','','luminance','alpha'),
 ('match-alpha','mask{mask-type:alpha}rect[mask]{mask-mode:match-source}','','match-source','alpha'),
 ('match-luma','mask{mask-type:luminance}rect[mask]{mask-mode:match-source}','','match-source','luminance'),
 ('specificity','[mask]{mask-mode:alpha}svg>rect{mask-mode:luminance}','','alpha','luminance'),
 ('source-order','[mask]{mask-mode:alpha}[mask]{mask-mode:luminance}','','luminance','luminance'),
 ('inline-over-author','[mask]{mask-mode:alpha}',' mask-mode:luminance','luminance','luminance'),
 ('author-important','[mask]{mask-mode:alpha!important}','mask-mode:luminance','alpha','luminance'),
 ('inline-important','[mask]{mask-mode:alpha!important}','mask-mode:luminance!important','luminance','luminance'),
 ('reset-initial','mask{mask-type:alpha}[mask]{mask-mode:luminance;mask-mode:initial}','','match-source','alpha'),
 ('reset-unset','mask{mask-type:alpha}[mask]{mask-mode:luminance;mask-mode:unset}','','match-source','alpha'),
 ('layer-order','@layer a,b;@layer a{[mask]{mask-mode:alpha}}@layer b{[mask]{mask-mode:luminance}}','','luminance','luminance'),
 ('layer-priority','@layer a,b;@layer a{[mask]{mask-mode:alpha!important}}@layer b{[mask]{mask-mode:luminance!important}}','','alpha','luminance'),
 ('multi','[mask]{mask-mode:alpha,luminance}','','',None),
 ('var','[mask]{mask-mode:var(--mode)}','','',None),
 ('revert','[mask]{mask-mode:revert}','','',None),
 ('all','[mask]{mask-mode:alpha;all:inherit}','','',None),
 ('alias','[mask]{svg-mask-mode:alpha}','','',None),
 ('extra-layout','[mask]{mask-mode:alpha;transform:translateX(1px)}','','',None),
 ('other-mask','[mask]{mask-mode:alpha;mask:none}','','',None),
]
def fixture(css,inline):
 return f'''<!doctype html><html><head><style>body{{margin:0;background:rgb(19 113 236)}}svg{{width:24px;height:24px;position:absolute;overflow:hidden;left:17px;top:13px}}{css}</style></head><body><svg viewBox="-1 -1 24 24"><defs><mask id=m x="-1" y="-1" width="23" height="24" maskUnits=userSpaceOnUse maskContentUnits=userSpaceOnUse><rect x="0" y="2" width="21" height="16" fill="rgb(255 255 255)"/><rect x="8" y="6" width="12" height="14" fill="rgb(0 0 0 / 0.5)"/><rect x="10" y="3" width="8" height="7" fill="rgb(255 255 255 / 0.5)"/></mask></defs><rect x="2" y="0" width="22" height="24" fill=white mask="url(#m)"{f' style="{inline}"' if inline else ''}/></svg></body></html>'''
rows=[]
with sync_playwright() as q:
 b=q.chromium.launch(executable_path=str(chrome.resolve()),chromium_sandbox=True)
 page=b.new_page(viewport={'width':96,'height':68},offline=True,java_script_enabled=False,service_workers='block',device_scale_factor=1)
 page.route('**/*',lambda r:r.abort())
 for name,css,inline,expected,source in cases:
  html=fixture(css,inline)
  raw=html.encode()
  row={'case':name,'html':SHA(raw),'status':'supported' if source else 'held'}
  if source:
   page.set_content(html)
   c=page.evaluate("""()=>[getComputedStyle(document.querySelector('rect[mask]')).maskMode,getComputedStyle(document.querySelector('mask')).maskType]""")
   assert c==[expected,source],(name,c,expected,source)
   pix=Image.open(BytesIO(page.screenshot())).convert('RGB').tobytes()
   row.update(consumer=expected,source=source,chrome=SHA(pix))
  if args.renderer:
   z=subprocess.run([str(args.renderer.resolve()), 'snapshot', '--certify-static', '--fixed-first-frame', '--standards-body-flow', '--viewport', '96', '68'],input=raw,capture_output=True,timeout=10)
   if source:
    assert not z.returncode and z.stdout,(name,z.stderr.decode())
    result=json.loads(z.stdout)
    assert result['certificate']['document_sha256']==SHA(raw)
    assert 'native-integral-svg-mask' in result['svg']
    page.set_content('<!doctype html><style>body{margin:0}</style>'+result['svg'])
    native=Image.open(BytesIO(page.screenshot())).convert('RGB').tobytes()
    assert native==pix,(name,SHA(native),SHA(pix))
    row['native']=SHA(native)
   else:
    assert z.returncode and not z.stdout,(name,z.stderr.decode())
  rows.append(row)
 b.close()
args.output.write_text(json.dumps({'rows':rows},indent=2)+'\n')
print(14,'positive',len(rows)-14,'held; native run',bool(args.renderer))
