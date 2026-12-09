"""Compare actual native Zig outline raster to Chromium's pinned same-face ink."""
import argparse
import base64
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET

from PIL import Image, ImageChops, ImageDraw, ImageFont
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
N70="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
SAMPLES=[(64,"Zig browser"),(48,"Outline proof"),(40,"Q S o g 2089")]
DRAW="""async ({font,text,size,x,y,width,height})=>{
 const face=new FontFace('Evidence', `url(data:font/ttf;base64,${font}) format('truetype')`);
 document.fonts.add(await face.load());
 const c=document.querySelector('canvas'); c.width=width; c.height=height;
 const g=c.getContext('2d');
 g.fillStyle='#fff';g.fillRect(0,0,width,height);
 g.fillStyle='#19354d';g.font=`${size}px Evidence`;g.fontKerning='none';g.textBaseline='alphabetic';
 g.fillText(text,x,y);
 return g.measureText(text).width;
}"""
def sha(b):return sha256(b).hexdigest()
def bounds(im):
    return ImageChops.difference(im,Image.new("RGB",im.size,"white")).getbbox()
def mask_sim(a,b):
    a,b=[x.convert("L").point(lambda v:255 if v<175 else 0) for x in (a,b)]
    union=ImageChops.lighter(a,b).histogram()[255]
    over=ImageChops.darker(a,b).histogram()[255]
    return over/union if union else 0
def main():
    p=argparse.ArgumentParser(description=__doc__)
    for flag in ("probe","font","chromium","rasterizer","output","image"):
        p.add_argument("--"+flag,type=Path,required=True)
    a=p.parse_args()
    blob=a.font.read_bytes()
    assert sha(blob)==N70 and sha(a.chromium.read_bytes())==PIN
    photo=[]; data=[]
    with TemporaryDirectory(prefix="zig-glyphs-") as d, sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True)
        for size,text in SAMPLES:
            cmd=[str(a.probe.resolve()),str(a.font.resolve()),str(size),text]
            svg=subprocess.check_output(cmd,timeout=5)
            assert svg==subprocess.check_output(cmd,timeout=5) and b"<text" not in svg
            node=ET.fromstring(svg)
            q="{http://www.w3.org/2000/svg}"
            n=len(list(node.iter(q+"path")))
            assert n==len(text.replace(" ",""))
            width,height=[int(node.attrib[x]) for x in ("width","height")]
            p_svg=Path(d)/"sample.svg"; p_svg.write_bytes(svg)
            p_png=Path(d)/"sample.png"
            subprocess.run([str(a.rasterizer.resolve()),str(p_svg),"--export-filename",str(p_png)],capture_output=True,check=True,timeout=8)
            im=Image.open(p_png).convert("RGB")
            with browser.new_context(offline=True,device_scale_factor=1,
                 viewport={"width":width,"height":height},service_workers="block") as ctx:
                page=ctx.new_page()
                page.set_content("<style>html,body{margin:0}canvas{display:block}</style><canvas></canvas>")
                advance=page.evaluate(DRAW,dict(font=base64.b64encode(blob).decode(),text=text,size=size,
                    x=float(node.attrib["data-origin"]),y=float(node.attrib["data-baseline"]),width=width,height=height))
                cr=Image.open(BytesIO(page.screenshot())).convert("RGB")
            assert im.size==cr.size==(width,height)
            overlap=mask_sim(im,cr)
            assert bounds(im) and bounds(cr), (text,bounds(im),bounds(cr))
            photo.append((im,cr))
            data.append(dict(text=text,size=size,paths=n,native_svg_sha256=sha(svg),native_bounds=bounds(im),
                             chromium_bounds=bounds(cr),native_rgb_sha256=sha(im.tobytes()),chromium_rgb_sha256=sha(cr.tobytes()),
                             ink_mask_overlap=overlap,chromium_advance=advance))
        browser.close()
    box=max(p[0].width for p in photo)+34
    top=97; total=top+sum(p[0].height+29 for p in photo)+12
    sheet=Image.new("RGB",(box*2+40,total),"#edf2f5")
    draw=ImageDraw.Draw(sheet)
    normal=ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",15)
    head=ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",24)
    draw.text((24,19),"TrueType outlines in Zig",font=head,fill="#19354d")
    draw.text((25,61),"Zig paths · no SVG text",font=normal,fill="#19354d")
    draw.text((box+24,61),"Chromium · same pinned font",font=normal,fill="#19354d")
    for a1,b in photo:
        sheet.paste(a1,(24,top));sheet.paste(b,(box+24,top))
        top+=a1.height+29
    sheet.save(a.image,optimize=True)
    a.output.write_text(json.dumps({"scope":"Native outline paths; isolated trusted-face proof, not page text renderer. No outline hinting, shaping or composite support.",
         "font_sha256":N70,"chromium_sha256":PIN,"native_probe_sha256":sha(a.probe.read_bytes()),"samples":data,
         "comparison_image_sha256":sha(a.image.read_bytes())},indent=2)+"\n")
    print(f"{len(data)} native path images with separately rendered Chromium references")
if __name__=="__main__":
    main()
