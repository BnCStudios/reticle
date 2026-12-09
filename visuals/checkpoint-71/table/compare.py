import argparse,hashlib,json,subprocess,glob
from pathlib import Path
from io import BytesIO
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright
here=Path(__file__).resolve().parent
root=Path.cwd()
chrome=Path(glob.glob('chromium-reference-local/browsers/chrome-headless-shell/*/*/chrome-headless-shell')[0]).resolve()
assert hashlib.sha256(chrome.read_bytes()).hexdigest()=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
font=Path(glob.glob('wpt-css-corpus-v12/wpt-*/fonts/Ahem.ttf')[0]).resolve()
assert hashlib.sha256(font.read_bytes()).hexdigest()=='b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448'
css=font.parent/'ahem.css'; af=(font.read_bytes(),css.read_bytes())
p = argparse.ArgumentParser()
p.add_argument("--native", type=Path, required=True)
p.add_argument("--previous", type=Path, required=True)
q = p.parse_args()
native, floor = q.native.resolve(), q.previous.resolve()
orig = (here / "table.html").read_bytes()
def para(inherited, selected=b'-webkit-match-parent', body_attribute=b''):
 return (b'<!doctype html><html><head><link rel="stylesheet" href="/fonts/ahem.css"><style>body {margin:0;font:10px/10px Ahem;text-align:'+inherited+b'}p{margin:0;width:120px;background:yellow;text-align:'+selected+b'}</style></head><body '+body_attribute+b'><p>XXX</p></body></html>')
def table(inherited=b'', selected=b''):
 return (orig.replace(b'td {',b'td,th {').replace(b'tr.first {',b'th{font-weight:400;'+selected+b'}table{'+inherited+b'}tr.first {').replace(b'<td class="left">XXXX</td>',b'<th class="left" scope="col">X</th>').replace(b'<td>XXX</td>',b'<td>XXXX</td>'))
sources={
 'parent_start':para(b'start'),
 'logical_end':para(b'end'),
 'physical_left':para(b'left'),
 'physical_right':para(b'right'),
 'physical_center':para(b'center'),
 'case_comments':para(b'end',b'/*a*/ -WeBkIt-MaTcH-PaReNt /*b*/'),
 'variable_alias':para(b'end',b'var(--match);--match:-webkit-match-parent'),
 'th_default_centers':table(),
 'th_default_inherits_end':table(b'text-align:end'),
 'th_prefixed_uses_start':table(b'',b'text-align:inherit;text-align:-webkit-match-parent'),
 'th_prefixed_uses_center':table(b'text-align:center',b'text-align:-webkit-match-parent'),
 'th_explicit_inherit_is_not_default':table(b'',b'text-align:inherit'),
}
rejected={
 'rtl_direction':para(b'start',body_attribute=b'dir="rtl"'),
 'auto_direction':para(b'start',body_attribute=b'dir="auto"'),
 'direction_css_unmodeled':para(b'start;direction:rtl'),
 'unprefixed_not_supported':para(b'end',b'match-parent'),
}
sha=lambda x:hashlib.sha256(x).hexdigest()
args=['snapshot','--viewport','180','100','--certify-static','--standards-body-flow','--font-regular','/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf','--wpt-ahem-css',str(css),'--wpt-ahem-font',str(font)]
def run(ev,html):return subprocess.run([str(ev),*args],input=html,capture_output=True,timeout=8)
out={'native_sha256':sha(native.read_bytes()),'baseline_sha256':sha(floor.read_bytes()),'chromium_sha256':sha(chrome.read_bytes()),'positive':{},'negative':{}}
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path=str(chrome),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 for k,data in sources.items():
  page=b.new_page(viewport=dict(width=180,height=100),device_scale_factor=1)
  def route(r):
   u=r.request.url
   if u=='http://table.test/':r.fulfill(body=data,content_type='text/html')
   elif u=='http://table.test/fonts/ahem.css':r.fulfill(body=af[1],content_type='text/css')
   elif u=='http://table.test/fonts/Ahem.ttf':r.fulfill(body=af[0],content_type='font/ttf')
   else:r.abort()
  page.route('**/*',route);page.goto('http://table.test/'); page.evaluate('document.fonts.ready')
  expect=Image.open(BytesIO(page.screenshot(path=here/(k+'-chrome.png')))).convert('RGB')
  got=run(native,data); prior=run(floor,data)
  row=dict(source_sha256=sha(data),exit=got.returncode,stderr=got.stderr.decode(),baseline_exit=prior.returncode,baseline_stdout=len(prior.stdout),baseline_error=prior.stderr.decode(),chromium=page.locator('p,th,td').evaluate_all('(nodes)=>nodes.map(n=>{const r=n.getBoundingClientRect();return [r.x,r.y,r.width,r.height]})'))
  if not got.returncode:
   x=json.loads(got.stdout);svg=here/(k+'-zig.svg');svg.write_text(x["svg"]);png=here/(k+'-zig.png')
   subprocess.run(['inkscape',str(svg),'--export-filename='+str(png)],check=True,capture_output=True)
   actual=Image.open(png).convert('RGB')
   if expect.size!=actual.size:raise ValueError((expect.size,actual.size))
   row.update(diff_pixels=sum(a!=b for a,b in zip(expect.getdata(),actual.getdata())),zig_rgb=sha(actual.tobytes()),chromium_rgb=sha(expect.tobytes()),diff_bounds=ImageChops.difference(expect,actual).getbbox())
  out['positive'][k]=row; page.close()
 b.close()
for k,data in rejected.items():
 x=run(native,data);out['negative'][k]={'source_sha256':sha(data),'exit':x.returncode,'stdout_bytes':len(x.stdout),'stderr':x.stderr.decode()}
print(json.dumps(out,indent=2))
