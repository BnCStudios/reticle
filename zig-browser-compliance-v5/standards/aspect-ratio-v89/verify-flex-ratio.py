#!/usr/bin/env python3
"""Compare native Flex ratio geometry and rectangles to pinned offline Chromium."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image
from playwright.sync_api import sync_playwright

CHROMIUM="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
CSP="default-src 'none'; style-src 'unsafe-inline'; script-src 'none'; object-src 'none'; base-uri 'none'"
SIZE=(420,260)
URL="https://fixture.invalid/flex-ratio.html"
COLORS=("red","blue","lime","orange","gold","navy","purple","gray")

def sha(b):
    return sha256(b).hexdigest()

def doc(style, parts=("", "", ""), detail=""):
    children="".join(f'<div class="item i{i+1}" style="background:{c};{part}"></div>'
        for i,(c,part) in enumerate(zip(COLORS,parts)))
    return (f'<!doctype html><html><head><style>body{{margin:0;background:white}}.flex{{display:flex;'
        f'background:silver;{style}}}{detail}</style></head><body><div class="flex">{children}</div></body></html>').encode()

def native(bin, raw, raster=True):
    args=[str(bin),"snapshot","--certify-static","--fixed-first-frame","--standards-body-flow",
          "--viewport",*(str(n) for n in SIZE)]
    p=subprocess.run(args,input=raw,capture_output=True,timeout=18)
    if p.returncode:
        assert not p.stdout
        return {"status":"refused","error":p.stderr.decode().strip(),"stdout":len(p.stdout)}
    out={"status":"rendered","snapshot_sha256":sha(p.stdout)}
    if raster:
        with TemporaryDirectory() as temp:
            svg,png=[Path(temp)/x for x in ("native.svg","native.png")]
            svg.write_text(json.loads(p.stdout)["svg"])
            subprocess.run(["inkscape",str(svg),"--export-filename="+str(png)],check=True,capture_output=True,timeout=18)
            img=Image.open(png).convert("RGB")
            assert img.size==SIZE
            out["rgb_sha256"]=sha(img.tobytes())
    return out

def chromium(b, raw):
    ctx=b.new_context(offline=True,java_script_enabled=False,service_workers="block",
        viewport={"width":SIZE[0],"height":SIZE[1]},device_scale_factor=1)
    try:
        ctx.route("**/*", lambda r: r.fulfill(status=200,body=raw,headers={
            "content-type":"text/html","content-security-policy":CSP}) if r.request.url==URL else r.abort())
        p=ctx.new_page()
        assert p.goto(URL).ok
        boxes=p.locator(".item").evaluate_all("""(ns)=>ns.map(e=>{const r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height]})""")
        computed=p.locator(".flex").evaluate("""e=>{const s=getComputedStyle(e);return [s.width,s.height]}""")
        img=Image.open(BytesIO(p.screenshot())).convert("RGB")
        assert img.size==SIZE and img.getcolors(1) is None
        return {"items":boxes,"tracks":computed,"rgb_sha256":sha(img.tobytes())}
    finally:
        ctx.close()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("baseline","candidate","chromium","out"):
        p.add_argument("--"+k,type=Path,required=True)
    q=p.parse_args()
    b={k:getattr(q,k).resolve() for k in ("baseline","candidate","chromium")}
    pins={k:sha(v.read_bytes()) for k,v in b.items()}
    assert pins['chromium']==CHROMIUM
    cases = {
        "row-natural-cross-after-grow":(doc("width:150px;align-items:start;",("flex:1;aspect-ratio:3/2;",)),[[0,0,150,100]]),
        "row-minimum-from-definite-stretched-cross":(doc("width:20px;height:100px;",("aspect-ratio:1;",)),[[0,0,100,100]]),
        "column-minimum-from-definite-stretched-cross":(doc("width:100px;height:20px;flex-direction:column;",("aspect-ratio:1;",)),[[0,0,100,100]]),
        "column-content-box-padding":(doc("width:200px;flex-direction:column;",("width:80px;aspect-ratio:2;padding:10px;overflow:hidden;",)),[[0,0,100,60]]),
        "column-border-box-padding":(doc("width:200px;flex-direction:column;",("width:100px;aspect-ratio:2;padding:10px;box-sizing:border-box;",)),[[0,0,100,50]]),
        "row-ratio-derived-cross-clamped-max":(doc("width:100px;",("aspect-ratio:1/2;max-height:100px;flex:1;",)),[[0,0,100,100]]),
        "explicit-percentage-row-cross":(doc("width:20px;height:100px;",("aspect-ratio:1;height:100%;",)),[[0,0,100,100]]),
        "row-visible-overhang-does-not-resize-flex-owner":(doc("width:20px;height:100px;",("aspect-ratio:1;",)).replace(b"</body>",b'<div class="item" style="background:blue;width:20px;height:20px"></div></body>'),[[0,0,100,100],[0,100,20,20]]),
    }
    negative = {
        "column-overhang-paints-across-following-flow-sibling":doc("width:100px;height:20px;flex-direction:column;",("aspect-ratio:1;",)).replace(b"</body>",b'<div class="item" style="background:blue;width:20px;height:20px"></div></body>'),
        "not-certified-wrapped-flex":doc("width:40px;height:100px;flex-wrap:wrap;",("aspect-ratio:1;",)),
        "cannot-clip-negative-reversed-overflow":doc("width:20px;height:100px;flex-direction:row-reverse;",("aspect-ratio:1;",)),
        "unproved-inline-content-in-ratio-flex-item":doc("width:100px;height:100px;",("aspect-ratio:1;",)).replace(b'class="item i1" style="background:red;aspect-ratio:1;"></div>',b'class="item i1" style="background:red;aspect-ratio:1;">text</div>'),
    }
    out={"pins":pins,"dimensions":SIZE,"authored":{},"negative":{}}
    with sync_playwright() as pw:
        ch=pw.chromium.launch(executable_path=str(b['chromium']),chromium_sandbox=True,
             args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
        for name,(raw,wanted) in cases.items():
            c=chromium(ch,raw)
            before=native(b['baseline'],raw,raster=False)
            after=native(b['candidate'],raw)
            assert c["items"]==wanted,(name,c,wanted)
            assert after.get("rgb_sha256")==c["rgb_sha256"],(name,c,after)
            out["authored"][name]={"html_sha256":sha(raw),"chromium":c,"candidate":after,"baseline":before}
        ch.close()
    for name,raw in negative.items():
        r=native(b['candidate'],raw)
        assert r["status"]=="refused",(name,r)
        out["negative"][name]=r
    q.out.write_text(json.dumps(out,indent=2,sort_keys=True)+"\n")
    print(len(out["authored"]),len(out["negative"]))

if __name__=="__main__":
    main()
