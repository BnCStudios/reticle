#!/usr/bin/env python3
"""Compare native Grid auto-fit, authored lines, and track growth to pinned offline Chromium."""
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
    repeat="width:300px;grid-template-columns:repeat(auto-fit,50px);grid-template-rows:40px;column-gap:10px;"
    at=("grid-column:3;grid-row:1","grid-column:5;grid-row:1")
    cases = {
        "empty-leading-middle-fit-gutters":(doc(repeat,at),[[0,0,50,40],[60,0,50,40]]),
        "fill-does-not-collapse":(doc(repeat.replace("auto-fit","auto-fill"),at),[[120,0,50,40],[240,0,50,40]]),
        "flexible-fit-rows-redistribute-after-collapse":(doc("width:50px;height:230px;grid-template:repeat(auto-fit,minmax(40px,1fr))/50px;row-gap:10px;",("","")),
            [[0,0,50,110],[0,120,50,110]]),
        "repeat-entirely-collapses-between-prefix-and-suffix":(doc("width:400px;grid-template:40px/30px repeat(auto-fit,40px) 70px;column-gap:10px;",
            ("grid-column:1;grid-row:1","grid-column:7;grid-row:1")), [[0,0,30,40],[40,0,70,40]]),
        "spanning-item-keeps-every-covered-track":(doc(repeat,("grid-column:2/5;grid-row:1",)),[[0,0,170,40]]),
        "leading-implicit-line-before-a-collapsed-grid":(doc(repeat+"grid-auto-columns:30px;",
            ("grid-column:-7;grid-row:1","grid-column:3;grid-row:1")), [[0,0,30,40],[40,0,50,40]]),
        "patterns-grow-backward-and-forward-from-explicit":(doc("width:100px;grid-template:40px/20px;grid-auto-columns:10px 15px 18px;",
            ("grid-column:-4;grid-row:1","grid-column:-3;grid-row:1","grid-column:1;grid-row:1","grid-column:3;grid-row:1")),
            [[0,0,15,40],[15,0,18,40],[33,0,20,40],[63,0,15,40]]),
        "negative-lines-read-uncollapsed-explicit-track-count":(doc(repeat,("grid-column:-2/-1;grid-row:1","grid-column:1;grid-row:1")),
            [[60,0,50,40],[0,0,50,40]]),
        "content-alignment-uses-post-collapse-track-area":(doc(repeat+"justify-content:center;",at),
            [[95,0,50,40],[155,0,50,40]]),
        "bounded-maximize-with-growth-cap":(doc("width:100px;grid-template:40px/minmax(10px,30px) minmax(20px,90px) 10px;column-gap:5px;"),
            [[0,0,30,40],[35,0,50,40],[90,0,10,40]]),
        "fit-max-content-definite-repeat-bound":(doc("width:max-content;max-width:400px;grid-template:50px/repeat(auto-fit,50px);column-gap:10px;grid-auto-columns:50px;",
            ("grid-column:1;grid-row:1","grid-column:3;grid-row:1")),[[0,0,50,50],[60,0,50,50]]),
        "fit-min-content-definite-repeat-bound":(doc("width:min-content;max-width:400px;grid-template:50px/repeat(auto-fit,minmax(30px,50px));column-gap:10px;grid-auto-columns:30px;",
            ("grid-column:1;grid-row:1","grid-column:2;grid-row:1")),[[0,0,30,50],[40,0,30,50]]),
    }
    negative = {
        "unproved-fit-repeat-geometry-changes-between-bases":doc("width:max-content;max-width:400px;grid-template:50px/repeat(auto-fit,50px);column-gap:10px;grid-auto-columns:50px;",("grid-column:1;grid-row:1","grid-column:6;grid-row:1")),
        "out-of-flow-item-not-invented-as-in-flow-occupant":doc(repeat,("position:absolute;grid-column:1;grid-row:1",)),
        "unproved-fit-intrinsic-without-repeat-ceiling":doc("width:max-content;grid-template:30px/repeat(auto-fit,50px);",("",)),
        "unproved-flex-mixed-with-finite-growth-caps":doc("width:160px;grid-template:30px/minmax(10px,40px) 1fr;",("","")),
        "unproved-fit-repeat-with-named-lines":doc("width:160px;grid-template:30px/repeat(auto-fit,[a] 20px [b]);",("",)),
        "unproved-fit-repeat-too-many-tracks":doc("width:500px;grid-template:30px/repeat(auto-fit,1px);",("",)),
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
