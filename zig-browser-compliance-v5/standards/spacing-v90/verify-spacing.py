import hashlib, io, json, subprocess, sys
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

C, N = sys.argv[1:]
assert hashlib.sha256(Path(C).read_bytes()).hexdigest() == "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
rows = [
    ("--g:1.5rem;padding-left:calc(var(--g)*.5)", 102, 0),
    ("--g:1.5rem;padding:0 calc(var(--g)*.5);padding-right:3px!important", 95, 0),
    ("--g:1.5rem;padding:0 calc(var(--g) - 4px);padding-left:5px", 105, 0),
    ("--zero:0;margin-top:13px;margin-top:calc(-1 * var(--zero))", 100, 0),
    ("--g:4px;margin-top:calc(2 * var(--g))", 100, 8),
    ("--g:2px;padding-left:calc(-1 * var(--g))", 90, 0),
]
with sync_playwright() as pw:
    b = pw.chromium.launch(executable_path=C, chromium_sandbox=True, args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    p = b.new_page(offline=True, viewport={"width":128,"height":60}, device_scale_factor=1)
    for css, width, y in rows:
        h = f'<!doctype html><style>body{{margin:0;background:#fff}}main{{display:block;width:80px;height:20px;padding:0 10px;background:#123456;{css}}}</style><main></main>'
        p.set_content(h)
        assert p.locator("main").evaluate("(e)=>{const r=e.getBoundingClientRect();return [r.width,r.y]}") == [width,y], css
        r = subprocess.run([N,"snapshot","--certify-static","--standards-body-flow","--recover-static-html","--viewport","128","60"],input=h.encode(),capture_output=True,timeout=20)
        assert not r.returncode,(css,r.stderr.decode())
        svg=json.loads(r.stdout)["svg"].encode()
        png=subprocess.check_output(["inkscape","--pipe","--export-type=png","--export-filename=-"],input=svg,stderr=subprocess.DEVNULL)
        actual = Image.open(io.BytesIO(png)).convert("RGB")
        expected = Image.open(io.BytesIO(p.screenshot(animations="disabled"))).convert("RGB")
        assert (actual.size,actual.tobytes())==(expected.size,expected.tobytes()),css
    b.close()
print(f"{len(rows)}/{len(rows)} spacing cases matched pinned Chromium geometry and every RGB pixel")
