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
sources={'auto_tracks':orig,
 'wrapping':orig.replace(b'border-collapse:collapse;',b'border-collapse:collapse; width:68px;').replace(b'>XXXX<',b'>XX XX<'),
 'empty_cell':orig.replace(b'>X</td>',b'></td>'),
 'strong_edges':orig.replace(b'tr.first {',b'tr.first td {border-bottom:4px solid black;} tr.first {')}
rejected={
 'spans':orig.replace(b'<td class="left">',b'<td class="left" colspan="2">'),
 'missing_admission':orig.replace(b'border-collapse:collapse;',b'border-collapse:separate;'),
 'competing_edges':orig.replace(b'tr.first {',b'td.left {border-bottom:4px solid black;} tr.first {'),
 'different_scope':orig.replace(b'</table></body>',b'</table><p>Visible sibling</p></body>'),
 'complex_cell':orig.replace(b'>XXXX<',b'><span>XXXX</span><'),
 'nonconfining_line':orig.replace(b'10px/10px Ahem',b'10px/4px Ahem'),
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
  row=dict(source_sha256=sha(data),exit=got.returncode,stderr=got.stderr.decode(),baseline_exit=prior.returncode,baseline_stdout=len(prior.stdout),baseline_error=prior.stderr.decode(),chromium=page.locator('td').evaluate_all('(nodes)=>nodes.map(n=>{const r=n.getBoundingClientRect();return [r.x,r.y,r.width,r.height]})'))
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
