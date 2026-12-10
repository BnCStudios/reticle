"""Native runtime vs sandboxed offline pinned Chromium; authored fixture, no WPT credit."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import subprocess
import tempfile
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser()
for name in ("chromium","native","report"):
    p.add_argument("--"+name,required=True,type=Path)
args=p.parse_args()
src=Path(__file__).with_name("production-tall-wrap.html").read_bytes()
def digest(path):
    return sha256(path.read_bytes()).hexdigest()
assert digest(args.chromium)=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(args.chromium.resolve()),chromium_sandbox=True,
        args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    context=browser.new_context(viewport={"width":128,"height":128},offline=True,java_script_enabled=False,
        service_workers="block")
    context.route("**/*",lambda r:r.abort())
    page=context.new_page()
    page.set_content(src.decode())
    geom=page.evaluate("""() => Array.from(document.querySelectorAll('#atoms,span,.after')).map(e=>{
      let r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height];
    })""")
    chrome=Image.open(BytesIO(page.screenshot())).convert("RGB")
    context.close()
    browser.close()
run=subprocess.run([str(args.native.resolve()),"snapshot","--certify-static","--standards-body-flow","--viewport","128","128",
    "--font-regular","/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
    "--font-bold","/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"],input=src,capture_output=True,timeout=10)
report=dict(renderer=digest(args.native),chromium=digest(args.chromium),fixture=sha256(src).hexdigest(),
    observed_chromium_geometry=geom,native_exit=run.returncode,stdout_bytes=len(run.stdout),stderr=run.stderr.decode())
if run.returncode==0:
    with tempfile.TemporaryDirectory() as t:
        t=Path(t)
        (t/"native.svg").write_text(json.loads(run.stdout)["svg"])
        subprocess.run(["inkscape",str(t/"native.svg"),"--export-area-page","--export-width=128","--export-height=128",
            f"--export-filename={t/'native.png'}"],check=True,capture_output=True)
        native=Image.open(t/"native.png").convert("RGB")
        difference=ImageChops.difference(chrome,native)
        report["different_pixels"]=sum(1 for px in difference.getdata() if any(px))
        report["native_rgb_sha256"]=sha256(native.tobytes()).hexdigest()
report["chromium_rgb_sha256"]=sha256(chrome.tobytes()).hexdigest()
args.report.write_text(json.dumps(report,indent=2)+"\n")
if run.returncode or report.get("different_pixels")!=0:
    raise SystemExit(1)
