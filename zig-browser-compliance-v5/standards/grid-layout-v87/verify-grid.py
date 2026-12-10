#!/usr/bin/env python3
"""Compare native implicit grid/placement/raster to pinned offline Chromium."""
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
    grid="width:90px;grid-template-columns:30px 30px 30px;grid-auto-rows:20px;"
    dense_spans=("grid-column:span 2","grid-column:span 2","")
    cases={
      "row-implicit-pattern":(doc("width:80px;grid-template-columns:40px 40px;grid-auto-rows:20px 30px;"),
            [[0,0,40,20],[40,0,40,20],[0,20,40,30]]),
      "implicit-definite-line":(doc("width:65px;grid-template:40px/20px;grid-auto-columns:15px 10px;",("grid-column:4;grid-row:1","grid-column:2;grid-row:1","grid-column:3;grid-row:1")),
            [[45,0,15,40],[20,0,15,40],[35,0,10,40]]),
      "implicit-negative-explicit-lines":(doc("width:80px;grid-template-columns:repeat(2,40px);grid-template-rows:20px;grid-auto-rows:30px;",("grid-column:-2/-1;grid-row:1","grid-column:1;grid-row:2","grid-column:2;grid-row:2")),
            [[40,0,40,20],[0,20,40,30],[40,20,40,30]]),
      "column-implicit-pattern":(doc("width:90px;height:80px;grid-template-rows:40px 40px;grid-auto-columns:20px 25px;grid-auto-flow:column;"),
            [[0,0,20,40],[0,40,20,40],[20,0,25,40]]),
      "row-sparse":(doc(grid,dense_spans),[[0,0,60,20],[0,20,60,20],[60,20,30,20]]),
      "row-dense":(doc(grid+"grid-auto-flow:dense row;",dense_spans),[[0,0,60,20],[0,20,60,20],[60,0,30,20]]),
      "intrinsic-grid-fixed-implicit-columns":(doc("width:min-content;height:90px;grid-template-rows:repeat(auto-fill,30px);row-gap:10px;column-gap:5px;grid-auto-columns:20px 25px;grid-auto-flow:column;"),
            [[0,0,20,30],[0,40,20,30],[25,0,25,30]]),
      "column-dense":(doc("width:100px;height:90px;grid-template-rows:30px 30px 30px;grid-auto-columns:20px;grid-auto-flow:dense column;",("grid-row:span 2","grid-row:span 2","")),
            [[0,0,20,60],[20,0,20,60],[0,60,20,30]]),
      "auto-fill-with-pattern-and-gap":(doc("width:130px;grid-template-columns:repeat(auto-fill,20px 30px);grid-auto-rows:20px;grid-column-gap:10px;",("","","","")),
            [[0,0,20,20],[30,0,30,20],[70,0,20,20],[100,0,30,20]]),
      "auto-fill-boundary-and-suffix":(doc("width:90px;grid-template-columns:10px repeat(auto-fill,20px) 10px;grid-auto-rows:20px;column-gap:5px;",("","","","")),
            [[0,0,10,20],[15,0,20,20],[40,0,20,20],[65,0,10,20]]),
      "auto-track-width-equal-stretch":(doc("width:100px;grid-template:30px/auto auto;",("width:20px","")),
            [[0,0,20,30],[60,0,40,30]]),
      "auto-track-height-equal-stretch":(doc("width:60px;height:100px;grid-template:auto auto/60px;",("height:20px","height:40px")),
            [[0,0,60,20],[0,40,60,40]]),
      "auto-track-height-start":(doc("width:60px;height:100px;grid-template:auto auto/60px;align-content:start;",("height:20px","height:40px")),
            [[0,0,60,20],[0,20,60,40]]),
      "percentage-child-area":(doc("width:100px;height:50px;grid-template:100%/100%;",("height:50%;width:30%",)),
            [[0,0,30,25]]),
      "all-implicit-and-preferred-size":(doc("width:100px;",("height:30px;width:25px","height:40px;width:30px")),
            [[0,0,25,30],[0,30,30,40]]),
      "equal-or-inverted-minmax":(doc("width:100px;height:50px;grid-template:50px/minmax(40px,10px) minmax(60px,60px);",("","")),
            [[0,0,40,50],[40,0,60,50]]),
    }
    negative={
      "no-auto-fit-alias":doc("width:100px;grid-template-columns:repeat(auto-fit,20px);grid-auto-rows:20px;"),
      "negative-line-auto-repeat":doc("width:100px;grid-template-columns:repeat(auto-fill,20px);grid-auto-rows:20px;",("grid-column:-2/-1",)),
      "unproved-flex-auto-interaction":doc("width:100px;grid-template:20px/auto 1fr;",("","")),
      "fixed-min-growth-not-alias":doc("width:100px;grid-template:20px/minmax(10px,80px);",("",)),
      "spanning-auto-contribution":doc("width:100px;grid-template:20px/auto auto;",("grid-column:span 2",)),
      "fractional-stretch-not-rounded":doc("width:51px;grid-template:20px/auto auto;",("width:10px","width:10px")),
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
