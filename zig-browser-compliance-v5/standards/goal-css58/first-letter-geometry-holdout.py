#!/usr/bin/env python3
"""Authored, non-score holdout: same pinned font bytes and independent Chromium line geometry."""
import argparse,base64,hashlib,importlib.util,io,json,subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from PIL import Image
from playwright.sync_api import sync_playwright

def box(rgb,predicate):
    pts=Image.frombytes("RGB",(800,600),rgb)
    coords=[(i%800,i//800) for i,v in enumerate(pts.getdata()) if predicate(*v)]
    return [min(q[0] for q in coords),min(q[1] for q in coords),max(q[0] for q in coords)+1,max(q[1] for q in coords)+1] if coords else None
def observe(rgb):
    return {"initial_ink":box(rgb,lambda r,g,b:g-r>16 and g-b>16),"following_marker":box(rgb,lambda r,g,b:b-r>100 and b-g>100)}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("workspace","native","output"):
        p.add_argument("--"+k,type=Path,required=True)
    a=p.parse_args()
    helper=Path(__file__).with_name("helpers")/"selectors-wpt.py"
    if not helper.is_file():helper=Path(__file__).parent.parent/"goal-css57/selectors-wpt.py"
    spec=importlib.util.spec_from_file_location("h",helper);h=importlib.util.module_from_spec(spec);spec.loader.exec_module(h)
    x=h.load_helpers(a.workspace);m=x.m;w=x.wpt
    assert (w.WIDTH,w.HEIGHT)==(800,600)
    font=Path(x.REGULAR).read_bytes()
    font_sha=hashlib.sha256(font).hexdigest()
    assert font_sha=="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
    assert m.digest(m.CHROME)==m.helper.CHROME_SHA
    compat_style="@font-face{font-family:OwnedPinnedNoto;src:url(data:font/ttf;base64,"+base64.b64encode(font).decode()+")} body{font-family:OwnedPinnedNoto}"
    def page(text,width):
        return ('<!doctype html><style>body{margin:0;color:black;background:white;font:16px/20px "Noto Sans";width:'+str(width)+'px}'
                '#test::first-letter{font-size:36px;line-height:2;color:lime}'
                '#next{width:32px;height:4px;background:blue}</style><div id=test>'+text+'</div><div id=next></div>').encode()
    flags=("--certify-static","--standards-body-flow","--recover-static-html","--font-regular",x.REGULAR)
    pairs=[]
    guards={}
    with sync_playwright() as pw:
        chrome=pw.chromium.launch(executable_path=str(m.CHROME),headless=True,chromium_sandbox=True,args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        ctx=chrome.new_context(viewport={"width":800,"height":600},service_workers="block",device_scale_factor=1)
        ctx.route("**/*",lambda route: route.abort())
        for label,text in [("ascii",")T)est"),("quote","»T»est"),("greek-punctuation",";T;est"),("two-source-byte-borders","⁋T⁋est"),("three-source-byte-borders","‘T’est")]:
            for width in (160,260):
                raw=page(text,width)
                c=ctx.new_page();c.set_content(raw.decode())
                c.add_style_tag(content=compat_style)
                c.evaluate("document.fonts.ready")
                assert c.evaluate('document.fonts.check("36px OwnedPinnedNoto")')
                with Image.open(io.BytesIO(c.screenshot())) as img:ch=observe(img.convert("RGB").tobytes())
                geometry=c.locator("#next").bounding_box();c.close()
                with TemporaryDirectory() as tmp:
                    n=w.zig_pixels(a.native,m.RASTER,raw,Path(tmp),"first-letter",native_args=flags)
                record={"name":label,"width":width,"source_sha256":hashlib.sha256(raw).hexdigest(),"chromium":ch,"chromium_next_geometry":geometry}
                if isinstance(n,dict):record["native"]=n;record["geometry_agrees"]=False
                else:
                    zig=observe(n[0]);record["native"]=zig
                    record["geometry_agrees"]=zig["following_marker"]==ch["following_marker"] and bool(zig["initial_ink"] and ch["initial_ink"]) and max(abs(a-b) for a,b in zip(zig["initial_ink"],ch["initial_ink"],strict=True))<=2
                pairs.append(record)
        chrome.close()
    for key,text in [("combining-mark","E\u0301"),("join-control","T\u200d"),("rtl-punctuation","؛T؛"),("non-punctuation-script","ЖT"),("unincluded-cmap","〈T〉")]:
        raw=page(text,260)
        got=subprocess.run([str(a.native),"snapshot","--viewport","800","600",*flags],input=raw,capture_output=True,timeout=7)
        guards[key]={"refused_atomically":got.returncode==1 and not got.stdout,"diagnostic":got.stderr.decode().splitlines()[0]}
    report={"authored_no_score":True,"native_sha256":m.digest(a.native),"chromium_sha256":m.helper.CHROME_SHA,"font_sha256":font_sha,
            "absolute_geometry":pairs,"guards":guards}
    a.output.write_text(json.dumps(report,indent=2)+"\n")
    print([(s["name"],s["width"],s["geometry_agrees"]) for s in pairs],guards)
if __name__=="__main__":main()
