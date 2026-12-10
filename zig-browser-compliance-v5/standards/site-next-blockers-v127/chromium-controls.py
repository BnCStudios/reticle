import argparse, hashlib, io, json, subprocess, tempfile
from pathlib import Path
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
p.add_argument('--chromium',type=Path,required=True)
p.add_argument('--native',type=Path)
a=p.parse_args()
sha=lambda b:hashlib.sha256(b).hexdigest()
assert sha(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
source=Path(__file__).with_name('controls.html').read_bytes()
with sync_playwright() as play:
    b=play.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    c=b.new_context(java_script_enabled=False,offline=True,service_workers='block',viewport=dict(width=128,height=144))
    c.route('**/*',lambda r:r.fulfill(status=200,body=source,content_type='text/html') if r.request.url=='https://lh.test/' else r.abort())
    page=c.new_page()
    assert page.goto('https://lh.test/').ok
    out=page.evaluate('''()=> [...document.querySelectorAll('.child')].map(e=> [getComputedStyle(e).minHeight,e.getBoundingClientRect().height,e.nextElementSibling.getBoundingClientRect().y])''')
    assert out==[['30px',30,30],['15px',15,48],['22px',22,73],['30px',45,121]],out
    ref=Image.open(io.BytesIO(page.screenshot())).convert("RGB")
    b.close()
report=dict(fixture_sha256=sha(source),chromium_sha256=sha(a.chromium.read_bytes()),computed_height_marker_y=out)
if a.native:
    native=subprocess.run([str(a.native.resolve()),'snapshot','--certify-static','--standards-body-flow','--viewport','128','144'],input=source,capture_output=True,timeout=20)
    assert native.returncode==0,native.stderr.decode()
    raw=json.loads(native.stdout)
    with tempfile.TemporaryDirectory() as tmp:
        svg=Path(tmp)/'frame.svg'
        png=Path(tmp)/'frame.png'
        svg.write_text(raw['svg'])
        subprocess.run(['inkscape',str(svg),'--batch-process','--export-area-page','--export-type=png',f'--export-filename={png}'],check=True,capture_output=True)
        rendered=Image.open(png).convert('RGB')
        assert ImageChops.difference(ref,rendered).getbbox() is None
    report.update(native_sha256=sha(a.native.read_bytes()),native_rgb_sha256=sha(rendered.tobytes()),chromium_rgb_sha256=sha(ref.tobytes()),different_pixels=0)
print(json.dumps(report,indent=2))
