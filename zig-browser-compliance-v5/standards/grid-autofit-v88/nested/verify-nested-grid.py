#!/usr/bin/env python3
"""Compare native nested Grid holder geometry and rectangles to pinned offline Chromium."""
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
    def nested(holder, grid, parts, detail=""):
        return doc(grid,parts,detail).replace(b".grid{",(".holder{"+holder+"}.grid{").encode(),1).replace(
            b'<body>',b'<body><div class="holder">',1).replace(b'</body>',b'</div></body>',1)
    cases = {
        "repeat-count-reads-holder-content-width":(nested("width:120px;padding:8px;border:2px solid black;",
            "grid-template-columns:repeat(auto-fill,25px);column-gap:5px;grid-auto-rows:20px;",("","","","","")),
            [[10,10,25,20],[40,10,25,20],[70,10,25,20],[100,10,25,20],[10,30,25,20]]),
        "bounded-auto-row-does-not-use-outer-viewport":(nested("width:100px;height:65px;border:3px solid black;",
            "grid-template:repeat(auto-fill,minmax(30px,auto))/50px 50px;",("","","")),
            [[3,3,50,30],[53,3,50,30],[3,33,50,0]]),
        "nested-grid-uses-holder-width-through-percent":(nested("width:120px;padding:4px 7px;",
            "width:100%;grid-template:30px/50% 50%;",("width:50%","")),
            [[7,4,30,30],[67,4,60,30]]),
        "nested-cap-with-existing-ordinary-block-margins":(nested("width:100px;padding:5px;border:2px solid black;",
            "margin-left:3px;margin-top:4px;width:70px;grid-template:20px/minmax(25px,auto) 25px;",("","")),
            [[10,11,45,20],[55,11,25,20]]),
    }
    negative = {
        "unproved-auto-width-holder":nested("display:block;", "grid-template:20px/50px;",("",)),
        "fractional-holder-not-promoted-through-grid":nested("width:100.5px;", "grid-template:20px/50px;",("",)),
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
