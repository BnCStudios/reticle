"""Verify trusted Noto page text via the native production snapshot and actual Chromium.

Both consume one original owned HTML file. The two pinned font files are
provided by the native host's explicit trusted paths and registered in
Chromium under that same author family from the exact bytes. No font URL is
part of page HTML/CSS. Document capture stays offline.
"""
from __future__ import annotations

import argparse
import base64
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET

from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont, ImageChops
from playwright.sync_api import sync_playwright

CHROME_VERSION="158.0.8127.107"
CHROME_SHA="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FONT_SHA={
    "regular":"89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
    "bold":"e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
}
WIDTH,HEIGHT=550,348
URL="https://owned.test/type-proof"
INK="#17392f"
ROWS=(
    ("r1","DESK NOTES / VOL 35",16.5,700,"left",46),
    ("r2","Volunteer schedule",33.5,700,"left",56),
    ("r3","Wednesday at 12:30",21.25,400,"left",50),
    ("r4","Meet at the west desk",19.5,400,"center",50),
    ("r5","Ready for review",20.75,700,"right",49),
    ("r6","West branch",17.75,400,"end",49),
)
NS="{http://www.w3.org/2000/svg}"

MOUNT_FONTS="""async faces => {
 const fs = await Promise.all(faces.map(({weight, data}) =>
   new FontFace('Noto Sans', `url(data:font/ttf;base64,${data}) format('truetype')`, {weight}).load()));
 for (const face of fs) document.fonts.add(face);
 await document.fonts.ready;
 return fs.map(({family,weight,status}) => ({family,weight,status}));
}"""
OBSERVE="""ids => {
 const box = ({x,y,width,height}) => ({x,y,width,height});
 return Object.fromEntries(ids.map(id=>{
   const el=document.getElementById(id),s=getComputedStyle(el),range=document.createRange();
   range.selectNodeContents(el);
   return [id,{text:el.textContent,fontSize:s.fontSize,fontWeight:s.fontWeight,textAlign:s.textAlign,
               family:s.fontFamily, block:box(el.getBoundingClientRect()),
               textRect:box(range.getBoundingClientRect())}];
 }));
}"""

def digest(raw):
    return sha256(raw).hexdigest()

def require(ok, reason, data=None):
    if not ok:
        raise ValueError(f"{reason}: {data!r}")

def fixture():
    rows="".join(f'<p id={id} style="font-size:{size}px;font-weight:{weight};text-align:{align};height:{height}px">{text}</p>'
                 for id,text,size,weight,align,height in ROWS)
    return ("""<!doctype html><html lang=en><head><meta charset=utf-8><title>Desk Notes: trusted typography</title>
<style>html{background-color:#17392f}
body{margin:12px 22px;padding:12px;background-color:#f9f6eb}
p{display:block;margin:0;color:#17392f;font-family:"Noto Sans";font-weight:400}
</style></head><body>"""+rows+"</body></html>").encode()

def run(exe, raw, flags, failure=None):
    result=subprocess.run([str(exe),"snapshot","--certify-static","--standards-body-flow",
                           "--viewport",str(WIDTH),str(HEIGHT),*flags],
                          input=raw,capture_output=True,timeout=15)
    if failure is not None:
        name,error=failure
        require(result.returncode==1 and not result.stdout and error.encode() in result.stderr,
                "native case did not give the intended atomic refusal", (name,error,result.returncode,result.stderr))
        return {"case":name,"diagnostic":error,"exit":result.returncode,"stdout_bytes":len(result.stdout),
                "stderr":result.stderr.decode(errors="replace").strip().splitlines()}
    require(result.returncode==0 and not result.stderr,"trusted-page native snapshot failed",
            (result.returncode,result.stderr.decode(errors="replace")))
    return json.loads(result.stdout),result.stdout

def chromium_reference(path, source, fonts):
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(path),chromium_sandbox=True)
        require(browser.version==CHROME_VERSION,"wrong runtime version",browser.version)
        with browser.new_context(offline=True,service_workers="block",device_scale_factor=1,
                                 viewport={"width":WIDTH,"height":HEIGHT}) as ctx:
            requests,blocked,errors=[],[],[]
            def route(r):
                if r.request.url==URL and r.request.method=="GET":
                    requests.append(r.request.url)
                    r.fulfill(status=200,content_type="text/html; charset=utf-8",body=source)
                else:
                    blocked.append(r.request.url)
                    r.abort()
            ctx.route("**/*",route)
            page=ctx.new_page()
            page.on("pageerror", lambda e:errors.append(str(e)))
            require(page.goto(URL,timeout=8000).ok, "did not load original source")
            mounted=page.evaluate(MOUNT_FONTS,[{"weight":weight,"data":base64.b64encode(fonts[key]).decode()}
                                              for weight,key in (("400","regular"),("700","bold"))])
            require([{**row,"family":row["family"].strip(chr(34))} for row in mounted]==[{"family":"Noto Sans","weight":str(w),"status":"loaded"} for w in (400,700)],
                    "fonts not both loaded",mounted)
            records=page.evaluate(OBSERVE,[row[0] for row in ROWS])
            cdp=ctx.new_cdp_session(page)
            cdp.send("DOM.enable");cdp.send("CSS.enable")
            root=cdp.send("DOM.getDocument",{"depth":0})["root"]["nodeId"]
            for id,text,sz,weight,al,_ in ROWS:
                node=cdp.send("DOM.querySelector",{"nodeId":root,"selector":"#"+id})["nodeId"]
                fs=cdp.send("CSS.getPlatformFontsForNode",{"nodeId":node})["fonts"]
                require(len(fs)==1 and fs[0]["isCustomFont"] and fs[0]["familyName"]=="Noto Sans"
                        and ("Bold" in fs[0]["postScriptName"])==(weight==700) and fs[0]["glyphCount"]>0,
                        "Chromium glyphs did not select the pinned face", (id,fs))
                records[id]["font"]=fs[0]
                expected=(text,f"{sz:g}px",str(weight),al)
                actual=tuple(records[id][key] for key in ("text","fontSize","fontWeight","textAlign"))
                require(actual==expected,"unexpected Chromium computed style",(id,actual,expected))
            png=page.screenshot(timeout=8000)
            require(requests==[URL] and not blocked and not errors,"unexpected page activity",(requests,blocked,errors))
        browser.close()
    return records,png

def native_runs(svg, records, font_bytes):
    definitions={node.attrib["id"] for node in svg.iter(NS+"path")}
    parsed={}
    for id,text,size,weight,align,_ in ROWS:
        row=records[id]["block"]
        parsed[id]=[]
    for glyph in svg.iter(NS+"use"):
        require(glyph.get("data-kind")=="trusted-glyph","legacy glyph appeared in trusted frame",glyph.attrib)
        ref=glyph.attrib["href"].removeprefix("#")
        match=re.fullmatch(r"nt([12])-(\d+)",ref)
        transform=re.fullmatch(r"translate\(([-0-9.]+) ([-0-9.]+)\) scale\(([-0-9.]+) ([-0-9.]+)\)",
                               glyph.attrib["transform"])
        require(match and transform and ref in definitions and glyph.get("fill")==INK,
                "unbound or misformatted native SVG glyph",glyph.attrib)
        face,byte=map(int,match.groups())
        x,y,scale_x,scale_y=map(float,transform.groups())
        matches=[id for id in parsed if records[id]["block"]["y"]<=y<
                 records[id]["block"]["y"]+records[id]["block"]["height"]]
        require(len(matches)==1 and scale_x==-scale_y,"native glyph outside its text row",(glyph.attrib,matches))
        parsed[matches[0]].append({"face":face,"glyph_byte":byte,"x":x,"baseline":y,"scale":scale_x})
    units={}
    for key,raw in font_bytes.items():
        with TTFont(BytesIO(raw),lazy=True) as font:
            units[key]=font["head"].unitsPerEm
    for id,text,size,weight,align,_ in ROWS:
        face,key=(1,"regular") if weight==400 else (2,"bold")
        glyphs=parsed[id]
        require(bytes(g["glyph_byte"] for g in glyphs)==text.replace(" ","").encode(),
                "wrong authored text in native outline sequence",(id,glyphs))
        require(all(g["face"]==face and abs(g["scale"]-size/(units[key]*2))<1e-7 for g in glyphs),
                "native outlines did not select requested face and fractional CSS size",(id,glyphs))
        require(all(a["x"]<b["x"] for a,b in zip(glyphs,glyphs[1:])),
                "native LTR positions are not monotonic",id)
        parsed[id]={"face":key,"glyphs":len(glyphs),"baseline":glyphs[0]["baseline"],
                    "positions":[g["x"] for g in glyphs],"scale":glyphs[0]["scale"]}
    return parsed


def ink_mask(im, box, background):
    rgb=im.crop(box).convert("RGB")
    bg=Image.new("RGB",rgb.size,background)
    diff=ImageChops.difference(rgb,bg).convert("L")
    return diff.point(lambda color:255 if color>=105 else 0)

def exact_color(im, xy):
    return tuple(im.getpixel(xy)[:3])

def match_samples(chromium, native, records):
    data=[]
    root_color=(23,57,47)
    body_color=(249,246,235)
    for im in (chromium,native):
        require(im.size==(WIDTH,HEIGHT),"unexpected screenshot size",im.size)
        require(exact_color(im,(1,1))==root_color and exact_color(im,(25,16))==body_color,
                "root/body paint missing in typography page")
    for id,text,size,weight,align,_ in ROWS:
        obs=records[id]
        block=obs["block"]
        box=tuple(int(v) for v in (block["x"],block["y"],block["x"]+block["width"],block["y"]+block["height"]))
        n,c=ink_mask(native,box,body_color),ink_mask(chromium,box,body_color)
        nb,cb=n.getbbox(),c.getbbox()
        require(nb and cb,"missing native or Chromium page ink",(id,nb,cb))
        nmid=(nb[0]+nb[2])/2
        cmid=(cb[0]+cb[2])/2
        # Horizontal gate bounds the core size/alignment shape, without promising
        # equal rasterization or browser baselines. Keep the visual overlap raw.
        require(abs(nmid-cmid)<=5 and abs((nb[2]-nb[0])-(cb[2]-cb[0]))<=7,
                "font/alignment horizontal witness outside fixture tolerance",(id,nb,cb))
        union=ImageChops.lighter(n,c).histogram()[255]
        intersect=ImageChops.darker(n,c).histogram()[255]
        data.append({"id":id,"font_size":size,"weight":weight,"alignment":align,
                     "native_ink_crop_bounds":nb,"chromium_ink_crop_bounds":cb,
                     "chromium_observation":obs,"native_vs_chromium_raw_mask_iou":intersect/union,
                     "horizontal_midpoint_delta_px":nmid-cmid,
                     "horizontal_ink_width_delta_px":(nb[2]-nb[0])-(cb[2]-cb[0]),
                     "vertical_ink_top_delta_px":nb[1]-cb[1]})
    return data

def contact(native,chrome,out):
    canvas=Image.new("RGB",(1188,549),"#eef1e7")
    d=ImageDraw.Draw(canvas)
    def f(size,bold=False):
        return ImageFont.truetype("/usr/share/fonts/truetype/lato/Lato-"+("Bold" if bold else "Regular")+".ttf",size)
    d.rounded_rectangle((15,14,1173,120),radius=19,fill="#17392f")
    d.text((37,26),"ZIG BROWSER LAB   /   CHECKPOINT 35",font=f(15,True),fill="#a7ebbc")
    d.text((35,46),"Pinned fonts in a real page.",font=f(45,True),fill="#fffcf4")
    for im,x,label in ((chrome,26,"Chromium · actual HTML screenshot"),(native,611,"Zig · native SVG paths rasterized")):
        d.rounded_rectangle((x-7,134,x+WIDTH+7,518),radius=14,fill="#fffcf4")
        d.text((x,140),label,font=f(16,True),fill="#17392f")
        canvas.paste(im,(x,168))
    d.text((27,526),"Same six text blocks and exact font bytes. Full pixel parity, shaping and hinting are not claimed.",
           font=f(15),fill="#17392f")
    canvas.save(out,optimize=True)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("native","chromium","rasterizer","font-regular","font-bold","output-directory"):
        p.add_argument("--"+key,type=Path,required=True)
    a=p.parse_args()
    native=a.native.resolve(strict=True); chromium=a.chromium.resolve(strict=True)
    out=a.output_directory.resolve(strict=True); rasterizer=a.rasterizer.resolve(strict=True)
    require(digest(chromium.read_bytes())==CHROME_SHA,"wrong Chromium executable")
    font_paths={"regular":a.font_regular.resolve(strict=True),"bold":a.font_bold.resolve(strict=True)}
    sources={key:path.read_bytes() for key,path in font_paths.items()}
    require({key:digest(raw) for key,raw in sources.items()}==FONT_SHA,"wrong trusted-font bytes")
    flags=[v for key in ("regular","bold") for v in ("--font-"+key,str(font_paths[key]))]
    source=fixture()
    prior=run(native,source,[],failure=("legacy profile refuses authored metrics","UnsupportedFontMetrics"))
    unknown=run(native,source.replace(b'Noto Sans',b'Unbundled Fictional Face'),flags,
                failure=("unbundled explicit family refuses trusted profile","UnsupportedFontFamilyMetrics"))
    font_fetch=run(native,source.replace(b"<style>",b'<style>@font-face{font-family:"Owned Page Font";src:url(https://owned.test/never-fetch.ttf)}',1),flags,
                   failure=("author-provided font URLs not admitted by trusted host mode","UnsupportedAtRule"))
    frame,published=run(native,source,flags)
    require(run(native,source,flags)[1]==published,"snapshot bytes not repeatable")
    svg=frame["svg"]
    root=ET.fromstring(svg)
    require(frame.get("typography")=="trusted-noto-ascii-unhinted/1" and frame["certificate"]["document_sha256"]==digest(source),
            "wrong native profile or source receipt",(frame.get("typography"),frame["certificate"]))
    require(not list(root.iter(NS+"text")) and len(list(root.iter(NS+"path")))>=30
            and not frame["actions"],"ordinary text did not emit outline-path page content")
    wanted,chrome_png=chromium_reference(chromium,source,sources)
    with TemporaryDirectory(prefix="owned-typography-") as td:
        src,dst=Path(td)/"native.svg",Path(td)/"native.png"
        src.write_text(svg,encoding="utf-8")
        subprocess.run([str(rasterizer),str(src),"--export-filename="+str(dst)],
                       check=True,capture_output=True,timeout=15)
        zig_png=dst.read_bytes()
    z,c=(Image.open(BytesIO(raw)).convert("RGB") for raw in (zig_png,chrome_png))
    sample=match_samples(c,z,wanted)
    trusted=native_runs(root,wanted,sources)
    for row in sample:
        row["native_outline_run"]=trusted[row["id"]]
    for file,raw in (("typography-fixture.html",source),("typography-native.svg",svg.encode()),("typography-native.png",zig_png),("typography-chromium.png",chrome_png)):
        (out/file).write_bytes(raw)
    comparison=out/"typography-comparison.png"
    contact(z,c,comparison)
    report={"scope":"Actual native production snapshot and pinned Chromium of one authored offline CSS page. Pinned-font selection, emitted outlines, split paint, and bounded horizontal ink alignment.",
         "not_claimed":["pixel parity","line baseline parity","font hinting","general fallback, shaping or untrusted web-font support"],
         "native_sha256":digest(native.read_bytes()),"chromium_sha256":CHROME_SHA,"chromium_version":CHROME_VERSION,
         "font_sha256":FONT_SHA,"html_sha256":digest(source),"native_svg_sha256":digest(svg.encode()),
         "native_png_sha256":digest(zig_png),"chromium_png_sha256":digest(chrome_png),
         "comparison_png_sha256":digest(comparison.read_bytes()),
         "native_typography_profile":frame["typography"],"native_css_certificate":frame["certificate"],
         "native_outline_path_count":len(list(root.iter(NS+"path"))),"native_snapshot_repeatable":True,
         "negative_cases":[prior,unknown,font_fetch],"rows":sample,
         "measured_max_abs_px":{k:max(abs(r[k]) for r in sample) for k in (
             "horizontal_midpoint_delta_px","horizontal_ink_width_delta_px","vertical_ink_top_delta_px")},
         "raster_comparison":"Unshifted 105/255 luminance-distance mask to background on each row; no hit-rate or pixel-parity assertion."}
    (out/"typography-diff.json").write_text(json.dumps(report,indent=2,sort_keys=True)+"\n",encoding="utf-8")
    print(f"{len(sample)} owned page rows; real native outline capture and Chromium same-face reference; three atomic refusals.")

if __name__=="__main__":
    main()
