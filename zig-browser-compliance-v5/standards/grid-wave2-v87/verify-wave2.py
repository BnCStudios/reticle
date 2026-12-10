#!/usr/bin/env python3
"""Compare native Grid alignment/visible overflow/raster to pinned offline Chromium."""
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
URL="https://fixture.invalid/grid.html"
COLORS=("red","blue","lime","orange","gold","navy","purple","gray")

def sha(b):
    return sha256(b).hexdigest()

def doc(style, parts=("", "", ""), detail=""):
    children="".join(f'<div class="item i{i+1}" style="background:{c};{part}"></div>'
        for i,(c,part) in enumerate(zip(COLORS,parts)))
    return (f'<!doctype html><html><head><style>body{{margin:0;background:white}}.grid{{display:grid;'
        f'background:silver;{style}}}{detail}</style></head><body><div class="grid">{children}</div></body></html>').encode()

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
        computed=p.locator(".grid").evaluate("""e=>{const s=getComputedStyle(e);return [s.gridTemplateColumns,s.gridTemplateRows]}""")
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
    cells = "width:100px;height:100px;grid-template:20px 20px/20px 20px;"
    boxes = ("grid-area:1/1","grid-area:1/2","grid-area:2/1","grid-area:2/2")
    exact_size = "width:0;height:0;grid-template:40px 40px/40px 40px;"
    cases = {
        "content-end-inside-border":(doc("width:100px;height:100px;border:7px solid black;grid-template:40px/30px;"
            "justify-content:end;align-content:end;",("",)),[[77,67,30,40]]),
        "content-center":(doc("width:100px;height:100px;grid-template:40px/50px;justify-content:center;align-content:center;",("",)),[[25,30,50,40]]),
        "content-space-between":(doc(cells+"justify-content:space-between;align-content:space-between;",boxes),[[0,0,20,20],[80,0,20,20],[0,80,20,20],[80,80,20,20]]),
        "content-space-around":(doc(cells+"justify-content:space-around;align-content:space-around;",boxes),[[15,15,20,20],[65,15,20,20],[15,65,20,20],[65,65,20,20]]),
        "content-space-evenly":(doc(cells+"justify-content:space-evenly;align-content:space-evenly;",boxes),[[20,20,20,20],[60,20,20,20],[20,60,20,20],[60,60,20,20]]),
        "spanning-area-includes-extra-gutters":(doc("width:100px;height:50px;grid-template:50px/20px 20px 20px;column-gap:5px;justify-content:space-between;",
            ("grid-area:1/1/2/3","grid-area:1/3")),[[0,0,60,50],[80,0,20,50]]),
        "single-slot-between-falls-back-start":(doc("width:80px;height:80px;grid-template:20px/20px;justify-content:space-between;align-content:space-between;",("",)),[[0,0,20,20]]),
        "single-slot-around-centers":(doc("width:80px;height:80px;grid-template:20px/20px;justify-content:space-around;align-content:space-around;",("",)),[[30,30,20,20]]),
        "visible-overflow-keeps-both-axes":(doc(exact_size,("grid-area:1/1;width:100px;height:30px","grid-area:2/2;width:30px;height:100px")),
            [[0,0,100,30],[40,40,30,100]]),
        "visible-overflow-keeps-source-paint-order":(doc(exact_size,("grid-area:1/1;width:100px;height:100px","grid-area:2/2;width:60px;height:60px")),
            [[0,0,100,100],[40,40,60,60]]),
        "around-negative-free-space-safe-position":(doc("width:50px;height:50px;justify-content:space-around;align-content:space-around;",
            ("width:100px;height:100px",)),[[0,0,100,100]]),
        "evenly-negative-free-space-safe-position":(doc("width:50px;height:50px;justify-content:space-evenly;align-content:space-evenly;",
            ("width:100px;height:100px",)),[[0,0,100,100]]),
        "between-negative-free-space-start":(doc("width:50px;height:50px;justify-content:space-between;align-content:space-between;",
            ("width:100px;height:100px",)),[[0,0,100,100]]),
    }
    negative = {
        "indefinite-block-bound-not-a-final-alignment-proof":doc("width:80px;min-height:80px;grid-template:20px/20px;align-content:end;",("",)),
        "unsafe-negative-center-not-silently-start":doc("width:50px;height:50px;justify-content:center;grid-template:100px/100px;",
            ("width:100px;height:100px",)),
        "unproved-fractional-inline-center":doc("width:81px;height:80px;grid-template:20px/20px;justify-content:center;",("",)),
        "clipped-overflow-not-visible":doc("width:0;height:0;overflow:hidden;grid-template:20px/20px;",("width:100px;height:100px",)),
        "unproved-opacity-overflow":doc(exact_size,("opacity:.5;grid-area:1/1;width:100px;height:100px",)),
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
