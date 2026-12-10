import hashlib, io, json, subprocess, sys, xml.etree.ElementTree as ET
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright

version = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
chrome = Path(sys.argv[1]); native = sys.argv[2]
assert hashlib.sha256(chrome.read_bytes()).hexdigest() == version
R = [
    ("box-sizing:content-box;-webkit-box-sizing:border-box", 80, "border-box"),
    ("-webkit-box-sizing:border-box;box-sizing:content-box", 100, "content-box"),
    ("box-sizing:content-box!important;-webkit-box-sizing:border-box", 100, "content-box"),
    ("box-sizing:content-box;-webkit-box-sizing:border-box!important", 80, "border-box"),
    ("-webkit-box-sizing:border-box!important;box-sizing:content-box!important", 100, "content-box"),
    ("--mode:border-box;-WEBKIT-BOX-SIZING:var(--mode)", 80, "border-box"),
    ("box-sizing:border-box;-webkit-box-sizing:var(--missing)", 100, "content-box"),
    ("box-sizing:border-box;-webkit-box-sizing:initial", 100, "content-box"),
    ("box-sizing:border-box;-webkit-box-sizing:unset", 100, "content-box"),
]
with sync_playwright() as pw:
    browser = pw.chromium.launch(executable_path=str(chrome), chromium_sandbox=True, args=["--disable-background-networking", "--host-resolver-rules=MAP * ~NOTFOUND"])
    page = browser.new_page(offline=True, viewport={"width": 128, "height": 60}, device_scale_factor=1)
    for declaration, expected_width, expected_value in R:
        html=f'<!doctype html><style>body{{margin:0;background:#fff}}main{{display:block;width:80px;height:20px;padding:0 10px;background:#123456;{declaration}}}</style><main></main>'
        page.set_content(html)
        assert page.locator("main").evaluate("(e)=>[e.getBoundingClientRect().width,getComputedStyle(e).boxSizing]") == [expected_width, expected_value]
        r = subprocess.run([native,"snapshot","--certify-static","--standards-body-flow","--recover-static-html","--viewport","128","60"],input=html.encode(),capture_output=True,timeout=20)
        assert r.returncode == 0, (declaration, r.stderr.decode())
        svg = json.loads(r.stdout)["svg"].encode()
        ET.fromstring(svg)
        raw = subprocess.check_output(["inkscape","--pipe","--export-type=png","--export-filename=-"],input=svg,stderr=subprocess.DEVNULL)
        actual = Image.open(io.BytesIO(raw)).convert("RGB")
        expected=Image.open(io.BytesIO(page.screenshot(animations="disabled"))).convert("RGB")
        assert actual.size==expected.size and actual.tobytes()==expected.tobytes(), declaration
    browser.close()
print(f"{len(R)}/{len(R)} native geometry and full RGB match pinned sandbox Chromium")
