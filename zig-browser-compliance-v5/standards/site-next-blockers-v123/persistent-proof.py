"""Drive one native session and one Chromium page with the same wheel events."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import subprocess
import tempfile
import time

from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

CHROMIUM_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
STEPS = [(0,0),(23,23),(17,40),(15,55),(400,127),(-500,0)]

p = argparse.ArgumentParser()
for k in ("chromium", "zig", "out"):
    p.add_argument("--"+k, type=Path, required=True)
a = p.parse_args()
a.out.mkdir(parents=True, exist_ok=True)
assert sha256(a.chromium.read_bytes()).hexdigest() == CHROMIUM_SHA
html = Path(__file__).with_name("sticky.html").read_bytes()

argv = [a.zig.resolve(),"scroll-fixture",Path(__file__).with_name("sticky.html").resolve(),"120","60"]
session = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
def read():
    s = session.stdout.readline()
    assert s, session.poll()
    return json.loads(s)
def send(**command):
    session.stdin.write(json.dumps(command)+"\n")
    session.stdin.flush()
    return read()
view = read()
assert view["state"] == {"revision":1,"offset_y":0,"max_y":127,"pointer":None}
records = []
with sync_playwright() as pw:
    browser = pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True,
                                args=["--disable-background-networking", "--host-resolver-rules=MAP * ~NOTFOUND"])
    ctx = browser.new_context(viewport={"width":120,"height":60}, device_scale_factor=1,
                              offline=True,java_script_enabled=False,service_workers="block")
    served = []
    url = "https://scroll.test/"
    def route(r):
        assert r.request.url == url and not served
        served.append(r.request.url)
        r.fulfill(status=200, body=html, content_type="text/html",
                  headers={"Content-Security-Policy":"default-src 'none'; style-src 'unsafe-inline'"})
    ctx.route("**/*",route)
    page = ctx.new_page()
    assert page.goto(url).ok
    page.mouse.move(99, 43)
    for i, (delta,y) in enumerate(STEPS):
        if delta:
            page.mouse.wheel(0,delta)
            for _ in range(80):
                if page.evaluate("scrollY") == y: break
                time.sleep(.04)
        geom = page.evaluate("""() => ({y:scrollY,h:document.scrollingElement.scrollHeight,
             sticky:document.querySelector('#sticky').getBoundingClientRect().top,
             below:document.querySelector('#below').getBoundingClientRect().top})""")
        assert geom == {"y":y,"h":187,"sticky":max(0,40-y),"below":52-y}, geom
        before = page.screenshot(path=str(a.out/f"chromium-{i}.png"))
        if delta:
            revision = view["state"]["revision"]
            view = send(command="wheel",revision=revision,delta_y=delta,x=99,y=43)
            assert view["state"] == {"revision":revision+1,"offset_y":y,"max_y":127,"pointer":{"x":99,"y":43}}
            stale = send(command="wheel",revision=revision,delta_y=-500,x=99,y=43)
            assert stale == {"error":"StaleRevision","state":view["state"]}
            invalid = send(command="wheel",revision=revision+1,delta_y=-500,x=120,y=43)
            assert invalid == {"error":"InvalidScrollPointer","state":view["state"]}
            assert send(command="current") == view
            if y == 127:
                assert send(command="wheel",revision=revision+1,delta_y=400,x=99,y=43) == view
        with tempfile.TemporaryDirectory() as t:
            svg = Path(t)/"frame.svg"
            svg.write_text(view["frame"]["svg"])
            pp = a.out.resolve()/f"native-{i}.png"
            subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page","--export-type=png",
                            "--export-width=120","--export-height=60",f"--export-filename={pp}"],
                           check=True,capture_output=True,timeout=10)
        with Image.open(pp) as got, Image.open(BytesIO(before)) as wanted:
            got, wanted = got.convert("RGB"), wanted.convert("RGB")
            assert ImageChops.difference(got,wanted).getbbox() is None, (i,geom)
            rgb = sha256(got.tobytes()).hexdigest()
        records.append({"wheel_delta":delta,"geometry":geom,"state":view["state"],"exact_rgb_sha256":rgb})
    browser.close()
assert served == [url]
assert records[0]["exact_rgb_sha256"] == records[-1]["exact_rgb_sha256"]
assert len({r["exact_rgb_sha256"] for r in records}) == 5
assert send(command="wheel",revision=view["state"]["revision"],delta_y=-500,x=99,y=43) == view
session.stdin.close()
assert session.wait(timeout=4) == 0
with tempfile.TemporaryDirectory() as work:
    for name, css in (("hidden-root","html{overflow:hidden}"), ("nested","body{overflow:auto}"), ("hover","#below:hover{background:red}")):
        doc = Path(work)/f"{name}.html"
        doc.write_bytes(html.replace(b"</style>", css.encode()+b"</style>"))
        out = subprocess.run([argv[0],argv[1],doc,*argv[3:]],input=b"",capture_output=True,timeout=5)
        assert out.returncode != 0 and not out.stdout, (name,out.stdout,out.stderr)
(a.out/"report.json").write_text(json.dumps({
    "scope":"Persistent native root wheel session on a bounded local authored fixture against Chromium wheel events",
    "fixture_sha256":sha256(html).hexdigest(),"chromium_sha256":CHROMIUM_SHA,
    "native_sha256":sha256(a.zig.read_bytes()).hexdigest(),"steps":records,
    "verified_controls":["stale revisions are inert","out-of-viewport pointer is inert","query echoes unchanged frame","at-boundary no-op retains revision","hidden root, independent scroll container and :hover refused"]
}, indent=2)+"\n")
