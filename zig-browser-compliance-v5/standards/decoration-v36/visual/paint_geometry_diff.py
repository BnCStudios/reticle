"""Render actual adjacent flow, HR, and bounded paint in a Zig/Chromium pair.

Only authored fixtures are used. Chromium receives the exact native input
bytes at a synthetic origin through an offline fulfilled route; it does not
connect to a website. PNGs are real screenshots or rasterized native SVG.
"""
from __future__ import annotations
import argparse
import base64
from collections import Counter
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET

from PIL import Image,ImageDraw,ImageFont
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
VERSION="158.0.8127.107"
ROOT="https://owned.test"
W,H=536,396
FONT_PIN={
    "regular":"89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
    "bold":"e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
}
NS="{http://www.w3.org/2000/svg}"

BASE="""html{background-color:#172d28}
body{margin:16px 24px;padding:16px;background-color:#f6efe1;font-family:"Noto Sans";font-weight:400;font-size:16px}
"""
RULE="""display:block;margin:0;padding:0;border:0;border-top:3px solid #456f58"""
FLAG="""border:0;border-top:4px solid #36654f;border-left:7px solid #bd5b3c;
border-right:9px solid #355878;border-bottom:6px solid #9b753c"""
PAGE_CSS=BASE+"""
#mast{display:block;height:30px;margin:0;padding:6px;background-color:#244b3c;color:#fff;font-size:15px;font-weight:700}
#title{display:block;height:33px;margin:0;padding:0;color:#142d27;font-size:23px;font-weight:700}
#rule{"""+RULE+""";margin-top:14px;margin-bottom:21px}
#rail{display:block;height:51px;margin-top:30px;margin-bottom:12px;padding:8px;background-color:#fff7ee;color:#152f28}
#signal{display:block;height:40px;margin-top:18px;margin-bottom:0;padding:8px;background-color:#9a3b2a;color:#fff;opacity:0.6}
#rail,#signal{"""+FLAG+"""}
#footer{display:block;height:25px;margin:0;padding:6px;color:#324d3e}
"""
STORY="""<div id=mast>FIELD NOTES / VOL 36</div><div id=title>Volunteer shift briefing</div><hr id=rule><div id=rail>Four-sided station marker</div><div id=signal>Overlay active / 60 percent</div><div id=footer>Wednesday 12:30 / West desk</div>"""

def src(styles,markup):
    return ("<!doctype html><html lang=en><head><meta charset=utf-8><title>Field Notes: paint and flow</title><style>"
            +styles+"</style></head><body>"+markup+"</body></html>").encode()

def doc_main():
    return src(PAGE_CSS,STORY)

def doc_solo():
    return src(BASE+"#rule{"+RULE+"}", "<hr id=rule>")

def doc_opacity():
    return src(BASE+"""#group{display:block;width:140px;height:40px;background-color:#9a3b2a;opacity:0.6;border:0;border-left:8px solid #355878}""","<div id=group>Group</div>")

def require(ok,reason,detail=None):
    if not ok: raise ValueError(f"{reason}: {detail!r}")

def sha(value):
    return sha256(value).hexdigest()

def run_native(exe,raw,flags=(),must_refuse=False):
    c=subprocess.run([str(exe),"snapshot","--certify-static","--standards-body-flow","--viewport",str(W),str(H),*flags],
                     input=raw,capture_output=True,timeout=15)
    detail={"exit":c.returncode,"stdout_bytes":len(c.stdout),
            "stderr":c.stderr.decode(errors="replace").strip().splitlines()}
    if must_refuse:
        require(c.returncode==1 and not c.stdout,"unsupported input did not refuse atomically",detail)
        return detail
    require(c.returncode==0 and not c.stderr,"native did not admit the authored fixture",detail)
    data=json.loads(c.stdout)
    require(data["certificate"]["document_sha256"]==sha(raw),"wrong native document receipt")
    return data,c.stdout

def rgba(s):
    return tuple(int(s[i:i+2],16) for i in (1,3,5))

def blended(upper,lower,n):
    return tuple(round(u*n+l*(1-n)) for u,l in zip(upper,lower,strict=True))

def near(x,y,d=0):
    return all(abs(a-b)<=d for a,b in zip(x,y,strict=True))

def xywh(rect):
    return tuple(rect[k] for k in ("x","y","width","height"))

OBSERVE="""ids=>{
  const rect=({x,y,width,height})=>({x,y,width,height});
  return {body:rect(document.body.getBoundingClientRect()),boxes:Object.fromEntries(ids.map(id=>{
    const e=document.getElementById(id),s=getComputedStyle(e);
    return [id,{box:rect(e.getBoundingClientRect()),opacity:s.opacity,background:s.backgroundColor,
       borders:['Top','Right','Bottom','Left'].map(side=>[s['border'+side+'Width'],s['border'+side+'Color'],s['border'+side+'Style']]),
       margins:[s.marginTop,s.marginBottom]}];
  }))};
}"""

INSTALL_FONTS="""async faces=>{
  for(const [weight,data] of faces){
    const face=new FontFace('Noto Sans', `url(data:font/ttf;base64,${data}) format('truetype')`, {weight});
    document.fonts.add(await face.load());
  }
  await document.fonts.ready;
}"""

def chromium(browser,raw,ids,fonts):
    with browser.new_context(offline=True,service_workers="block",
                             viewport={"width":W,"height":H},device_scale_factor=1) as ctx:
        hits,blocked=[],[]
        def route(r):
            if r.request.url==ROOT+"/fixture" and r.request.method=="GET":
                hits.append(r.request.url)
                r.fulfill(status=200,body=raw,content_type="text/html; charset=utf-8")
            else:
                blocked.append(r.request.url)
                r.abort()
        ctx.route("**/*",route)
        page=ctx.new_page()
        require(page.goto(ROOT+"/fixture",timeout=8000).ok,"offline fixture navigation failed")
        page.evaluate(INSTALL_FONTS,[(weight,base64.b64encode(fonts[face]).decode())
                                    for weight,face in (("400","regular"),("700","bold"))])
        geom=page.evaluate(OBSERVE,ids)
        cdp=ctx.new_cdp_session(page)
        cdp.send("DOM.enable");cdp.send("CSS.enable")
        doc=cdp.send("DOM.getDocument",{"depth":0})["root"]["nodeId"]
        for id in ids:
            node=cdp.send("DOM.querySelector",{"nodeId":doc,"selector":"#"+id})["nodeId"]
            fs=cdp.send("CSS.getPlatformFontsForNode",{"nodeId":node})["fonts"]
            if id != "rule":
                require(len(fs)==1 and fs[0]["isCustomFont"] and fs[0]["familyName"]=="Noto Sans",
                        "Chromium did not use the pinned text face",(id,fs))
                geom["boxes"][id]["chromium_font"]=fs[0]
        png=page.screenshot(timeout=8000)
        require(hits==[ROOT+"/fixture"] and not blocked,"unexpected requests",(hits,blocked))
    return geom,png

def from_png(raw):
    with Image.open(BytesIO(raw)) as image:
        require(image.size==(W,H),"unexpected frame size",image.size)
        return image.convert("RGB")

def raster(tool,svg):
    with TemporaryDirectory(prefix="zig-paint-v36-") as d:
        a,b=Path(d)/"proof.svg",Path(d)/"proof.png"
        a.write_text(svg,encoding="utf-8")
        subprocess.run([str(tool),str(a),"--export-filename="+str(b)],check=True,capture_output=True,timeout=12)
        return b.read_bytes()

def sample(c,n,witnesses):
    rows={}
    for tag,(pt,expected,tol) in witnesses.items():
        cr,zi=c.getpixel(pt),n.getpixel(pt)
        require(near(cr,expected,tol) and near(zi,expected,tol),
                "CSS paint witness failed",(tag,pt,expected,cr,zi,tol))
        rows[tag]={"point":pt,"expected_rgb":expected,"chromium_rgb":cr,"native_rgb":zi,
                   "rounding_tolerance_per_channel":tol}
    return rows

def runs(im,points,color,tolerance=0):
    return [i for i,pt in points if near(im.getpixel(pt),color,tolerance)]

def pixels(im):
    return im.get_flattened_data() if hasattr(im,"get_flattened_data") else im.getdata()

def opacity_text_witness(c,n,rect):
    x,y,w,h=map(int,xywh(rect))
    base=rgba("#f6efe1")
    isolated=blended(rgba("#ffffff"),base,.6)
    reblended=blended(rgba("#ffffff"),blended(rgba("#9a3b2a"),base,.6),.6)
    roi=(x+12,y+7,x+min(w-10,350),y+h-7)
    counts={}
    for engine,im in (("chromium",c),("native",n)):
        count=sum(near(pixel,isolated,1) for pixel in pixels(im.crop(roi)))
        require(count>=10,"opaque text interior did not blend as a group",(engine,count,isolated,reblended))
        counts[engine]=count
    return {"roi":roi,"isolated_source_over_expected_rgb":isolated,
            "independent_primitive_blending_wrong_rgb":reblended,"near_color_pixel_count":counts}

def midpoint(b):
    x,y,w,h=map(int,xywh(b))
    return x+w//2,y+h//2

def story_samples(c,n,geom):
    b={k:row["box"] for k,row in geom["boxes"].items()}
    x,y,w,h=map(int,xywh(b["rail"]))
    require(y==b["rule"]["y"]+b["rule"]["height"]+30,"Chromium did not collapse HR bottom / marker top margin",b)
    require(b["signal"]["y"]==y+h+18,"Chromium did not collapse ordinary adjacent margins",b)
    xh,yh,wh,hh=map(int,xywh(b["rule"]))
    require(hh==3,"Chromium horizontal rule size",b["rule"])
    sx,sy,sw,sh=map(int,xywh(b["signal"]))
    base=rgba("#f6efe1")
    witnesses={
        "horizontal_rule":((xh+wh//2,yh+1),rgba("#456f58"),0),
        "pre_rule_gap":((xh+wh//2,yh-1),base,0),
        "post_rule_gap":((xh+wh//2,yh+hh),base,0),
        "top_border":((x+w//2,y+1),rgba("#36654f"),0),
        "right_border":((x+w-3,y+h//2),rgba("#355878"),0),
        "bottom_border":((x+w//2,y+h-2),rgba("#9b753c"),0),
        "left_border":((x+2,y+h//2),rgba("#bd5b3c"),0),
        "rule_to_rail_collapsed_gap":((x+w//2,y-1),base,0),
        "rail_to_signal_collapsed_gap":((sx+sw//2,sy-1),base,0),
        "opacity_fill":((sx+sw-20,sy+sh//2),blended(rgba("#9a3b2a"),base,0.6),1),
        "opacity_left_border":((sx+3,sy+sh//2),blended(rgba("#bd5b3c"),base,0.6),1),
        "opacity_right_border":((sx+sw-3,sy+sh//2),blended(rgba("#355878"),base,0.6),1),
        "root_canvas":((1,1),rgba("#172d28"),0),
        "body_canvas":((27,19),base,0),
    }
    thickness={}
    for engine,im in (("chromium",c),("native",n)):
        hr_runs=runs(im,((j,(xh+wh//2,j)) for j in range(yh-4,yh+hh+4)),rgba("#456f58"))
        top_runs=runs(im,((j,(x+w//2,j)) for j in range(y-4,y+9)),rgba("#36654f"))
        right_runs=runs(im,((j,(j,y+h//2)) for j in range(x+w-14,x+w+3)),rgba("#355878"))
        bottom_runs=runs(im,((j,(x+w//2,j)) for j in range(y+h-10,y+h+4)),rgba("#9b753c"))
        left_runs=runs(im,((j,(j,y+h//2)) for j in range(x-4,x+13)),rgba("#bd5b3c"))
        signal_runs=runs(im,((j,(sx+sw//2,j)) for j in range(sy-5,sy+9)),
                         blended(rgba("#36654f"),base,.6),1)
        actual=[hr_runs,top_runs,right_runs,bottom_runs,left_runs,signal_runs]
        expected=[range(yh,yh+3),range(y,y+4),range(x+w-9,x+w),range(y+h-6,y+h),range(x,x+7),range(sy,sy+4)]
        require(actual==list(map(list,expected)),"rule/border pixel position or thickness differs",(engine,actual))
        thickness[engine]=[len(v) for v in actual]
    corners={}
    for key,roi in (("upper_left",(x,y,x+12,y+12)),("upper_right",(x+w-12,y,x+w,y+12)),
                    ("lower_left",(x,y+h-12,x+12,y+h)),("lower_right",(x+w-12,y+h-12,x+w,y+h))):
        cc,zz=c.crop(roi),n.crop(roi)
        corners[key]={"roi":roi,"exact_rgb_pixels":sum(a==b for a,b in
                      zip(pixels(cc),pixels(zz),strict=True)),"pixels":cc.width*cc.height}
    return {"samples":sample(c,n,witnesses),"isolated_opacity_text":opacity_text_witness(c,n,b["signal"]),
            "sampled_thickness_px_order_hr_top_right_bottom_left_translucent_top":thickness,
            "observed_border_corners_not_a_gate":corners}

def photo(c,z,path):
    canvas=Image.new("RGB",(1142,599),"#eef1e9")
    draw=ImageDraw.Draw(canvas)
    def f(size,heavy=False):
        return ImageFont.truetype("/usr/share/fonts/truetype/lato/Lato-"+("Bold" if heavy else "Regular")+".ttf",size)
    draw.rounded_rectangle((14,14,1128,121),radius=22,fill="#172d28")
    draw.text((36,26),"ZIG BROWSER LAB   /   CHECKPOINT 36",font=f(15,True),fill="#a7ebbc")
    draw.text((35,48),"Rules, edges, and transparency.",font=f(43,True),fill="#fffcf4")
    for im,x,label in ((c,25,"CHROMIUM  /  actual screenshot"),(z,582,"ZIG  /  rasterized native SVG")):
        draw.rounded_rectangle((x-7,134,x+W+7,568),radius=14,fill="#fffcf4")
        draw.text((x,141),label,font=f(15,True),fill="#17392f")
        canvas.paste(im,(x,165))
    draw.text((25,577),"Same authored page; geometry and selected pixels verified. Typography or other whole-frame pixels may differ.",
              font=f(15),fill="#17392f")
    canvas.save(path,optimize=True)

def inspect_svg(svg,required=False):
    root=ET.fromstring(svg)
    groups=[node for node in root.iter(NS+"g") if node.get("opacity") is not None]
    evidence=[{"opacity":node.get("opacity"),"children":dict(Counter(child.tag.removeprefix(NS) for child in node.iter() if child is not node))}
              for node in groups]
    if required:
        matching=[node for node in groups if abs(float(node.attrib["opacity"])-.6)<.002]
        require(len(matching)==1 and any(node.attrib.get("data-kind")=="trusted-glyph" for node in matching[0].iter())
                and any(node.tag in (NS+"rect",NS+"path",NS+"polygon") and node.get("fill") is not None
                        for node in matching[0].iter()), "native did not group true outline glyphs and background together",evidence)
    return evidence

def case(browser,native,raster_tool,raw,ids,font_paths,font_data):
    flag=[arg for face in ("regular","bold") for arg in ("--font-"+face,str(font_paths[face]))]
    frame,encoded=run_native(native,raw,flags=flag)
    require(frame.get("typography")=="trusted-noto-ascii-unhinted/1","native trusted profile not engaged",frame.get("typography"))
    require(frame.get("compositing")=="ordered-border-and-leaf-opacity/1","native compositing lane not engaged",frame.get("compositing"))
    require(run_native(native,raw,flags=flag)[1]==encoded,"native CLI did not repeat byte-identically")
    geom,c_png=chromium(browser,raw,ids,font_data)
    require(xywh(geom["body"])==xywh(frame["body_geometry"]),"body box differs",(geom,frame["body_geometry"]))
    svg=frame["svg"]
    z_png=raster(raster_tool,svg)
    evidence={"input_sha256":sha(raw),"native_svg_sha256":sha(svg.encode()),"native_png_sha256":sha(z_png),
              "chromium_png_sha256":sha(c_png),"native_receipt":frame["certificate"],
              "native_compositing":frame["compositing"],"chromium":geom}
    return evidence,(from_png(c_png),from_png(z_png)),(c_png,z_png,svg)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("native","chromium","rasterizer","output-directory","font-regular","font-bold"):
        p.add_argument("--"+name,type=Path,required=True)
    p.add_argument("--prior-native",type=Path,help="Optional previous binary: require same exact page to fail closed before V36")
    a=p.parse_args()
    native=a.native.resolve(strict=True);chrome=a.chromium.resolve(strict=True)
    raster_tool=a.rasterizer.resolve(strict=True);out=a.output_directory.resolve(strict=True)
    require(sha(chrome.read_bytes())==PIN,"wrong Chromium executable")
    font_paths={"regular":a.font_regular.resolve(strict=True),"bold":a.font_bold.resolve(strict=True)}
    font_data={name:path.read_bytes() for name,path in font_paths.items()}
    require({name:sha(raw) for name,raw in font_data.items()}==FONT_PIN,"wrong trusted fonts")
    prior=None
    if a.prior_native is not None:
        previous=a.prior_native.resolve(strict=True)
        flag=[arg for face in ("regular","bold") for arg in ("--font-"+face,str(font_paths[face]))]
        prior=run_native(previous,doc_main(),flags=flag,must_refuse=True)
        prior["native_sha256"]=sha(previous.read_bytes())
        prior["same_input_sha256"]=sha(doc_main())
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(chrome),chromium_sandbox=True)
        require(browser.version==VERSION,"wrong running browser version",browser.version)
        main="mast title rule rail signal footer".split()
        story,images,main_raw=case(browser,native,raster_tool,doc_main(),main,font_paths,font_data)
        story["paint_geometry_witnesses"]=story_samples(*images,story["chromium"])
        story["native_opacity_groups"]=inspect_svg(main_raw[-1],required=True)
        solo,pics,_=case(browser,native,raster_tool,doc_solo(),["rule"],font_paths,font_data)
        solo["pixel_witnesses"]=sample(*pics,{"solo_rule":(midpoint(solo["chromium"]["boxes"]["rule"]["box"]),rgba("#456f58"),0)})
        group,pics,grp_raw=case(browser,native,raster_tool,doc_opacity(),["group"],font_paths,font_data)
        b=group["chromium"]["boxes"]["group"]["box"]
        x,y,w,h=map(int,xywh(b)); base=rgba("#f6efe1")
        group["pixel_witnesses"]=sample(*pics,{"opacity_border":((x+3,y+h//2),blended(rgba("#355878"),base,0.6),1),
            "opacity_background":((x+w-8,y+h//2),blended(rgba("#9a3b2a"),base,.6),1)})
        group["native_opacity_groups"]=inspect_svg(grp_raw[-1],required=True)
        browser.close()
    for name,contents in (("paint-flow-fixture.html",doc_main()),("paint-flow-chromium.png",main_raw[0]),
        ("paint-flow-native.png",main_raw[1]),("paint-flow-native.svg",main_raw[2].encode())):
        (out/name).write_bytes(contents)
    contact=out/"paint-flow-comparison.png"
    photo(*images,contact)
    report={"native_sha256":sha(native.read_bytes()),"chromium_sha256":PIN,"chromium_version":VERSION,
            "scope":"Owned static fixtures; real Chromium screenshots and native SVG rasterizations. Strict named body-flow profile.",
            "not_claimed":["whole-frame pixel equality","general CSS paint compliance","opacities combined with untested features"],
            "comparison_png_sha256":sha(contact.read_bytes()),"font_sha256":FONT_PIN,"previous_release_atomic_control":prior,"page":story,"solo_horizontal_rule":solo,"opacity_group":group}
    (out/"paint-flow-diff.json").write_text(json.dumps(report,indent=2,sort_keys=True)+"\n",encoding="utf-8")
    print("Owned paint/flow page, a solo HR, and an opacity group paired with real Chromium; actual contact sheet written.")

if __name__=="__main__":
    main()
