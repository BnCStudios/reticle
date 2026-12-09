"""Compare an owned responsive page using exact Bootstrap heading declarations."""
from __future__ import annotations

import argparse
import base64
from hashlib import sha256
from io import BytesIO
import json
import re
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET

from PIL import Image, ImageDraw, ImageFont
from playwright.sync_api import sync_playwright

CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FONTS = {"400": "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
         "700": "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5"}
WIDTHS = (639, 640, 641, 642, 768, 1199, 1200, 1440)
SHEET_WIDTHS = (640, 1199, 1200, 1440)
HEIGHT = 320
ORIGIN = "https://authored-fixture.test/field-notes"
SVG = "{http://www.w3.org/2000/svg}"
INK = (23, 47, 39)
CSS = """html{background-color:#18322b}
body{margin:20px 28px;padding:18px;background-color:#f4eee1;color:#172f27;font-family:"Noto Sans";font-size:16px;font-weight:400}
#station{display:block;margin:0;padding:7px;background-color:#235642;color:#fff;font-size:15px;font-weight:700;line-height:20px}
h1{display:block;margin:14px 0 9px;padding:0;%s}
.h1,h1{font-size:calc(1.375rem + 1.5vw)}
@media (min-width:1200px){.h1,h1{font-size:2.5rem}}
#summary{display:block;margin:0;padding:0;color:#425247;font-size:16px;line-height:22px}
#notice{display:block;margin:24px 0 0;padding:9px;background-color:#dbc8ab;color:#172f27;line-height:22px}
#issue{display:block;margin:18px 0 0;padding:0;color:#425247;font-size:14px;line-height:19px}
"""
MARKUP = """<div id=station>FIELD NOTES / VOL 37</div><h1 id=headline>Trail conditions</h1><div id=summary>West crossing open. Follow the marked approach.</div><div id=notice>Desk update / Next review at 14:30</div><div id=issue>Operations bulletin / Wednesday</div>"""
VARIANTS = {"responsive-size": "font-weight:400;line-height:52px", "exact-heading": "font-weight:500;line-height:1.2",
            "weight-501": "font-weight:501;line-height:1.2"}
OBSERVE = """() => {
 const query=(x)=>({x:x.x,y:x.y,width:x.width,height:x.height});
 const photo=(e)=>{const s=getComputedStyle(e);return {rect:query(e.getBoundingClientRect()),fontSize:s.fontSize,fontWeight:s.fontWeight,lineHeight:s.lineHeight};};
 return {threshold:matchMedia('(min-width:1200px)').matches,body:photo(document.body),targets:Object.fromEntries(
   ['station','headline','summary','notice','issue'].map(id=>[id,photo(document.getElementById(id))]))};
}"""


def hash_bytes(raw):
    return sha256(raw).hexdigest()


def check(ok, label, data=None):
    if not ok:
        raise ValueError(f"{label}: {data!r}")


def fixture(variant):
    return ("<!doctype html><html lang=en><head><meta charset=utf-8><title>Field Notes / Responsive</title><style>"
            + CSS % VARIANTS[variant] + "</style></head><body>" + MARKUP + "</body></html>").encode()


def chromium(browser, raw, width, fonts):
    with browser.new_context(offline=True,service_workers="block",viewport={"width":width,"height":HEIGHT},
                             device_scale_factor=1) as context:
        requests = []
        def route(req):
            url, method = req.request.url, req.request.method
            requests.append((url, method))
            if (url, method) == (ORIGIN, "GET"):
                req.fulfill(status=200, content_type="text/html; charset=utf-8", body=raw)
            else:
                req.abort()
        context.route("**/*", route)
        page = context.new_page()
        check(page.goto(ORIGIN,timeout=8000).ok, "document did not load")
        page.evaluate("""async fonts=>{for(const [weight,data] of fonts){
            const face=new FontFace('Noto Sans', 'url(data:font/ttf;base64,'+data+') format("truetype")',{weight});
            document.fonts.add(await face.load());}await document.fonts.ready;}""",
            [(weight,base64.b64encode(raw).decode()) for weight,raw in fonts.items()])
        geometry = page.evaluate(OBSERVE)
        cdp = context.new_cdp_session(page)
        cdp.send("DOM.enable"); cdp.send("CSS.enable")
        document = cdp.send("DOM.getDocument",{"depth":0})["root"]["nodeId"]
        for name,target in geometry["targets"].items():
            node = cdp.send("DOM.querySelector",{"nodeId":document,"selector":"#"+name})["nodeId"]
            profiles=cdp.send("CSS.getPlatformFontsForNode",{"nodeId":node})["fonts"]
            check(len(profiles)==1 and profiles[0]["isCustomFont"] and profiles[0]["familyName"]=="Noto Sans", "wrong Chromium face", profiles)
            target["face"]=profiles[0]["postScriptName"]
        screenshot=page.screenshot(timeout=8000)
        check(requests==[(ORIGIN,"GET")],"unexpected Chromium requests",requests)
    return geometry,screenshot


def native(exe, raw, width, fonts, extra):
    run = [str(exe), "snapshot", "--certify-static", "--standards-body-flow",
           "--viewport", str(width), str(HEIGHT), "--font-regular", str(fonts["400"]),
           "--font-bold", str(fonts["700"]), *extra]
    result = subprocess.run(run, input=raw, capture_output=True, timeout=15)
    repeat = subprocess.run(run, input=raw, capture_output=True, timeout=15)
    check((result.returncode,result.stdout,result.stderr)==(repeat.returncode,repeat.stdout,repeat.stderr),
          "native replay not byte-identical", width)
    proof = {"exit":result.returncode,"stdout_bytes":len(result.stdout),"stderr":result.stderr.decode().splitlines()}
    if result.returncode:
        check(result.returncode==1 and not result.stdout,"native failure was not atomic",proof)
        return proof, None
    check(not result.stderr,"unexpected native diagnostic",proof)
    data=json.loads(result.stdout)
    check(data["certificate"]["document_sha256"]==hash_bytes(raw),"wrong document receipt")
    proof["certificate"]=data["certificate"]
    return proof,data["svg"]


def mask(png, bounds, ink):
    with Image.open(BytesIO(png)) as source:
        im=source.convert("RGB")
        x,y,w,h=(round(bounds[k]) for k in ("x","y","width","height"))
        pts=[(tx,ty) for ty in range(max(y,0),min(im.height,y+h)) for tx in range(max(x,0),min(im.width,x+w))
             if max(abs(a-b) for a,b in zip(im.getpixel((tx,ty)),ink))<90]
        if not pts:
            return None
        return [min(p[0] for p in pts),min(p[1] for p in pts),
                max(p[0] for p in pts)+1,max(p[1] for p in pts)+1]


def svg_facts(svg):
    root=ET.fromstring(svg)
    glyphs=[]
    for element in root.iter(SVG+"use"):
        pos=re.fullmatch(r"translate\((\S+) (\S+)\) scale\((\S+) (\S+)\)",element.get("transform",""))
        if pos:
            x,y,scale,_=map(float,pos.groups())
            glyphs.append({"x":x,"baseline":y,"size_css_px":round(scale*2000,5),"href":element.get("href"),
                           "fill":element.get("fill")})
    notice=[{k:float(e.get(k)) for k in ("x","y","width","height")} for e in root.iter(SVG+"rect") if e.get("fill")=="#dbc8ab"]
    # Notice text is the same ink color; position separates the headline run.
    headline=[g for g in glyphs if g["fill"]=="#172f27" and 86<g["baseline"]<136]
    return {"headline_glyphs":headline,"notice_rect":notice}


def paint_probe(png):
    with Image.open(BytesIO(png)) as raw:
        image=raw.convert("RGB")
        points={"root":(2,2),"body":(31,23),"station":(49,42),"notice":(image.width-70,205)}
        return {name:list(image.getpixel(pos)) for name,pos in points.items()}


def rasterize(svg, width, inkscape):
    with TemporaryDirectory(prefix="responsive-v37-") as tmp:
        src,out=Path(tmp)/"native.svg",Path(tmp)/"native.png"
        src.write_text(svg)
        subprocess.run([inkscape,str(src),"--export-area-page",f"--export-width={width}",
                        f"--export-height={HEIGHT}",f"--export-filename={out}"],
                       check=True, capture_output=True,timeout=15)
        return out.read_bytes()


def sheet(folder, rows, variant):
    sizes={640:360,1199:565,1200:565,1440:675}
    width,height=1180,1080
    im=Image.new("RGB",(width,height),"#14261f")
    draw=ImageDraw.Draw(im)
    def label(pos,text,size,color):
        font=ImageFont.truetype("/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",size)
        draw.text(pos,text,fill=color,font=font)
    label((36,22),"FIELD NOTES  /  RESPONSIVE TYPE",33,"#f4eee1")
    label((38,69),variant+"   |   same original HTML  /  offline viewport captures",18,"#b8d0bd")
    for idx,row in enumerate(r for r in rows if r["width"] in SHEET_WIDTHS):
        vw=row["width"]; y=115+idx*236
        label((38,y),f"{vw}px     {row['chromium']['targets']['headline']['fontSize']}",17,"#f4eee1")
        for x,engine in ((38,"chromium"),(604,"native")):
            label((x,y+28),engine.upper(),13,"#b8d0bd")
            name=folder/f"{variant}-{vw}-{engine}.png"
            if engine=="native" and row.get("native",{}).get("exit")!=0:
                label((x,y+70),"No native frame emitted",16,"#efbc9a")
                continue
            with Image.open(name) as raw:
                cap=raw.convert("RGB")
                # Use equal scales within each Chromium/native pair.
                # Larger viewport crops are left-aligned when needed.
                cap.thumbnail((sizes[vw],185),Image.Resampling.LANCZOS)
                im.paste(cap.crop((0,0,min(cap.width,538),cap.height)),(x,y+52))
    im.save(folder/f"{variant}-contact.png")


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--native",type=Path)
    p.add_argument("--native-extra",nargs=argparse.REMAINDER,default=[])
    p.add_argument("--regular",type=Path,default=Path("/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"))
    p.add_argument("--bold",type=Path,default=Path("/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"))
    p.add_argument("--inkscape",default="inkscape")
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    paths={"400":a.regular,"700":a.bold}
    fonts={weight:path.read_bytes() for weight,path in paths.items()}
    for weight,digest in FONTS.items():
        check(hash_bytes(fonts[weight])==digest,"font pin changed",weight)
    check(hash_bytes(a.chromium.read_bytes())==CHROME,"Chromium pin changed")
    a.output.mkdir(parents=True,exist_ok=True)
    report={"viewport_height":HEIGHT,"chromium_sha256":CHROME,"native_sha256":hash_bytes(a.native.read_bytes()) if a.native else None,
            "fonts":{w:hash_bytes(raw) for w,raw in fonts.items()},"variants":{}}
    with sync_playwright() as pw, pw.chromium.launch(executable_path=str(a.chromium.resolve()),
                 headless=True,chromium_sandbox=True,args=["--disable-background-networking"]) as browser:
        report["chromium_version"]=browser.version
        for variant in VARIANTS:
            raw=fixture(variant)
            (a.output/f"{variant}.html").write_bytes(raw)
            rows=[]
            for width in WIDTHS:
                bounds, png=chromium(browser,raw,width,fonts)
                target=bounds["targets"]["headline"]
                check(abs(float(target["fontSize"][:-2])-(40 if width>=1200 else 22+width*0.015))<0.001,
                      "Chromium responsive size drift",(width,target))
                check(bounds["threshold"]==(width>=1200),"Chromium threshold drift",width)
                check(target["fontWeight"] == {"exact-heading":"500","responsive-size":"400","weight-501":"501"}[variant],"weight drift")
                expected_face=("NotoSans-Bold" if variant=="weight-501" else "NotoSans-Regular")
                check(target["face"]==expected_face,"wrong matched font resource",target)
                stem=a.output/f"{variant}-{width}"
                (stem.with_name(stem.name+"-chromium.png")).write_bytes(png)
                row={"width":width,"chromium":bounds,"chromium_headline_mask":mask(png,target["rect"],INK),"chromium_rgb_probes":paint_probe(png)}
                if a.native:
                    proof, svg=native(a.native.resolve(),raw,width,paths,a.native_extra)
                    row["native"]=proof
                    if svg:
                        out=rasterize(svg,width,a.inkscape)
                        row["native_svg"]=facts=svg_facts(svg)

                        refs=[re.fullmatch(r"#nt([12])-(\d+)",g["href"] or "") for g in facts["headline_glyphs"]]
                        face=2 if variant=="weight-501" else 1
                        row["geometry_checks"]={"headline_authored_face_and_text": all(ref and int(ref[1])==face for ref in refs)
                            and [int(ref[2]) for ref in refs if ref]==list(b"Trailconditions"),
                            "headline_size_matches": bool(facts["headline_glyphs"]) and all(
                            abs(g["size_css_px"]-float(target["fontSize"][:-2]))<=0.016 for g in facts["headline_glyphs"]),
                            "notice_rect_matches": len(facts["notice_rect"])==1 and all(
                                abs(facts["notice_rect"][0][k]-bounds["targets"]["notice"]["rect"][k])<=0.032
                                for k in ("x","y","width","height"))}
                        row["native_headline_mask"]=mask(out,target["rect"],INK)
                        if row["native_headline_mask"] and row["chromium_headline_mask"]:
                            row["headline_ink_bbox_delta_px"]=[x-y for x,y in zip(
                                row["native_headline_mask"],row["chromium_headline_mask"],strict=True)]
                        row["native_rgb_probes"]=paint_probe(out)
                        row["selected_rgb_probes_match"]=row["native_rgb_probes"]==row["chromium_rgb_probes"]
                        (stem.with_name(stem.name+"-native.svg")).write_text(svg)
                        (stem.with_name(stem.name+"-native.png")).write_bytes(out)
                rows.append(row)
            sheet(a.output,rows,variant)
            report["variants"][variant]={"html_sha256":hash_bytes(raw),"rows":rows}
    (a.output/"responsive.json").write_text(json.dumps(report,indent=2)+"\n")


if __name__=="__main__":
    main()
