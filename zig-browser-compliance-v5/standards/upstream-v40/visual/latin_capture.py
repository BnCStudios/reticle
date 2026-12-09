"""Verify real pinned Latin glyph outlines in native vs Chromium page rendering."""
import argparse
import base64
from hashlib import sha256
from html import escape
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET

from fontTools.ttLib import TTFont
from PIL import Image,ImageDraw,ImageFont
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FONT_SHA={
 "400":"89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
 "700":"e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
}
ROWS=(("r1","Café Noël",400,29.5),("r2","Crème brûlée",700,32.25),("r3","São Paulo",400,24.0))
W,H=540,278
NS="{http://www.w3.org/2000/svg}"
ORIGIN="https://owned-latin-v40.test/proof"
INK="#1f4034"
CSS="""html{background-color:#18322b}
body{margin:16px 22px;padding:16px;background-color:#f6efe1;color:#1f4034;font-family:"Noto Sans";font-size:16px;font-weight:400;line-height:22px}
#marker{display:block;margin:0;padding:5px;background-color:#235140;color:#fff;font-size:15px;font-weight:700;line-height:20px}
p{display:block;margin:0;padding:0;height:48px;line-height:44px;color:#1f4034}
#r1{margin-top:8px}
#r2{background-color:#e4d1b6}
#foot{display:block;margin:6px 0 0;padding:0;color:#405648}
"""
FONT_LOAD="""async defs=>{
 for(const [weight,data] of defs){
   const f=new FontFace('Noto Sans','url(data:font/ttf;base64,'+data+') format("truetype")',{weight});
   document.fonts.add(await f.load());
 }
 await document.fonts.ready;
}"""
OBSERVE="""ids=>Object.fromEntries(ids.map(id=>{
 const e=document.getElementById(id),r=e.getBoundingClientRect(),s=getComputedStyle(e);
 return [id,{text:e.textContent,rect:{x:r.x,y:r.y,width:r.width,height:r.height},weight:s.fontWeight,size:s.fontSize}];
}))"""


def check(ok,label,info=None):
    if not ok:
        raise ValueError(f"{label}: {info!r}")


def hash_(raw):
    return sha256(raw).hexdigest()


def page(first=None):
    rows="".join(f'<p id={id} style="font-size:{size:g}px;font-weight:{weight}">'+escape(first if id=="r1" and first is not None else text)+"</p>"
                 for id,text,weight,size in ROWS)
    return ('<!doctype html><html lang=en><head><meta charset=utf-8><title>Field Notes / Latin type</title><style>'+CSS+
            '</style></head><body><div id=marker>FIELD NOTES / LATIN TYPE</div>'+rows+
            '<div id=foot>Trusted face / precomposed text</div></body></html>').encode()


def chromium(exe,raw,fonts):
    with sync_playwright() as pw,pw.chromium.launch(executable_path=str(exe.resolve()),
                   chromium_sandbox=True,args=["--disable-background-networking"]) as browser:
        check(browser.version=="158.0.8127.107","wrong Chromium version",browser.version)
        with browser.new_context(offline=True,service_workers="block",device_scale_factor=1,
                             viewport={"width":W,"height":H}) as ctx:
            routes=[]
            def route(r):
                routes.append(r.request.url)
                if r.request.url==ORIGIN and r.request.method=="GET":
                    r.fulfill(status=200,body=raw,content_type="text/html; charset=utf-8")
                else:
                    r.abort()
            ctx.route("**/*",route)
            p=ctx.new_page()
            check(p.goto(ORIGIN,timeout=9000).ok,"Chrome did not load")
            p.evaluate(FONT_LOAD,[(k,base64.b64encode(v).decode()) for k,v in fonts.items()])
            obs=p.evaluate(OBSERVE,[r[0] for r in ROWS])
            cdp=ctx.new_cdp_session(p)
            cdp.send("DOM.enable");cdp.send("CSS.enable")
            root=cdp.send("DOM.getDocument",{"depth":0})["root"]["nodeId"]
            for name,text,weight,size in ROWS:
                n=cdp.send("DOM.querySelector",{"nodeId":root,"selector":"#"+name})["nodeId"]
                fs=cdp.send("CSS.getPlatformFontsForNode",{"nodeId":n})["fonts"]
                check(len(fs)==1 and fs[0]["isCustomFont"] and fs[0]["postScriptName"]==("NotoSans-Bold" if weight==700 else "NotoSans-Regular"),
                      "unexpected Chromium fallback",(name,fs))
                check((obs[name]["text"],obs[name]["weight"],float(obs[name]["size"][:-2]))==(text,str(weight),size),
                      "Chromium fixture differs",obs[name])
                obs[name]["used_face"]=fs[0]["postScriptName"]
            shot=p.screenshot(timeout=9000)
            check(routes==[ORIGIN],"unexpected network",routes)
    return obs,shot


def native(exe,paths,raw,extra):
    cmd=[str(exe.resolve()),"snapshot","--certify-static","--standards-body-flow","--viewport",str(W),str(H),
         "--font-regular",str(paths["400"].resolve()),"--font-bold",str(paths["700"].resolve()),*extra]
    p=subprocess.run(cmd,input=raw,capture_output=True,timeout=15)
    q=subprocess.run(cmd,input=raw,capture_output=True,timeout=15)
    check((p.returncode,p.stdout,p.stderr)==(q.returncode,q.stdout,q.stderr),"native retry changed output")
    state={"exit":p.returncode,"stdout_bytes":len(p.stdout),"stderr":p.stderr.decode().splitlines()}
    if p.returncode:
        check(p.returncode==1 and not p.stdout,"native refusal not atomic",state)
        return state,None
    check(not p.stderr,"unexpected success diagnostic",state)
    rendered=json.loads(p.stdout)
    state["certificate"]=rendered["certificate"]
    state["typography"]=rendered["typography"]
    check(rendered["certificate"]["document_sha256"]==hash_(raw),"native document receipt changed")
    return state,rendered["svg"]


def verify_glyphs(svg,geometry,font_bytes):
    root=ET.fromstring(svg)
    maps={}
    outlines={e.get("id"):e for e in root.iter(NS+"path") if e.get("id")}
    for w,x in font_bytes.items():
        with TTFont(BytesIO(x),lazy=True) as f:
            maps[w]=(f["head"].unitsPerEm,{k:f.getGlyphID(v) for k,v in f.getBestCmap().items()})
    groups={key:[] for key,_,_,_ in ROWS}
    for g in root.iter(NS+"use"):
        if g.get("fill")!=INK:
            continue
        match=re.fullmatch(r"translate\((\S+) (\S+)\) scale\((\S+) (\S+)\)",g.get("transform",""))
        ref=(g.get("href") or "").removeprefix("#")
        kind=re.fullmatch(r"(nu|nt)([12])-(\d+)",ref)
        check(match and kind and ref in outlines and g.get("data-kind")=="trusted-glyph","not a trusted mapped outline",g.attrib)
        x,y,sx,sy=map(float,match.groups())
        hit=[key for key,box in geometry.items() if box["rect"]["y"]<=y<box["rect"]["y"]+box["rect"]["height"]]
        check(len(hit)==1,"glyph outside expected authored line",g.attrib)
        groups[hit[0]].append((kind[1],int(kind[2]),int(kind[3]),x,y,sx,sy))
    result={}
    for id,text,weight,size in ROWS:
        glyphs=groups[id]; vis=[c for c in text if c!=" "]; em,cmap=maps[str(weight)]
        check(len(glyphs)==len(vis),"wrong glyph count",(id,glyphs,vis))
        seq=[]
        for c,(kind,face,value,x,y,sx,sy) in zip(vis,glyphs,strict=True):
            check(face==(2 if weight==700 else 1) and abs(sx-size/(2*em))<1e-7 and sx==-sy,"wrong face or size",(id,c,face,sx))
            expect=cmap[ord(c)] if kind=="nu" else ord(c)
            check(value==expect and (ord(c)<128 or kind=="nu"),"outline did not match original scalar",(c,kind,value,expect))
            seq.append({"character":c,"face":face,"glyph_id":cmap[ord(c)],"reference":f"{kind}{face}-{value}",
                        "x":x,"baseline":y,"scale":sx})
        check(all(g1["x"]<g2["x"] for g1,g2 in zip(seq,seq[1:])),"non-monotone pen placement",seq)
        result[id]=seq
    return result


def raster(svg,out,tool):
    src,png=out/"latin-native.svg",out/"latin-native.png"
    src.write_text(svg)
    subprocess.run([tool,str(src),"--export-area-page",f"--export-width={W}",f"--export-height={H}",
                    f"--export-filename={png}"],check=True,capture_output=True,timeout=15)
    return png.read_bytes()


def bbox(raw,rect):
    with Image.open(BytesIO(raw)) as im:
        rgb=im.convert("RGB")
        points=[]
        x,y,w,h=[int(rect[k]) for k in ("x","y","width","height")]
        for py in range(y,y+h):
            for px in range(x,x+w):
                c=rgb.getpixel((px,py))
                if max(abs(a-b) for a,b in zip(c,(31,64,52),strict=True))<75:
                    points.append((px,py))
        check(points,"no dark text pixels",rect)
        return (min(x for x,_ in points),min(y for _,y in points),1+max(x for x,_ in points),1+max(y for _,y in points))


def contact(folder,shots):
    im=Image.new("RGB",(1125,384),"#172d28");d=ImageDraw.Draw(im)
    font=Path("/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf")
    def label(x,y,text,size,c="#f6efe1"):
        d.text((x,y),text,font=ImageFont.truetype(font,size),fill=c)
    label(13,14,"FIELD NOTES / PRECOMPOSED LATIN",28)
    label(13,51,"Same original UTF-8 bytes and trusted fonts • no shaping parity claim",15)
    for i,engine in enumerate(("Chromium","Zig")):
        x=13+i*555
        label(x,80,engine,15)
        if shots[i]:
            with Image.open(BytesIO(shots[i])) as picture:
                im.paste(picture.convert("RGB"),(x,105))
        else:
            label(x,155,"No frame emitted",16,"#efc0a9")
    im.save(folder/"latin-comparison.png")


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--native",type=Path)
    p.add_argument("--prior",type=Path)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--rasterizer",default="inkscape")
    p.add_argument("--fonts",type=Path,default=Path("/usr/share/fonts/truetype/noto"))
    p.add_argument("--native-extra",nargs=argparse.REMAINDER,default=[])
    a=p.parse_args()
    a.output.mkdir(parents=True,exist_ok=True)
    paths={"400":a.fonts/"NotoSans-Regular.ttf","700":a.fonts/"NotoSans-Bold.ttf"}
    fonts={k:v.read_bytes() for k,v in paths.items()}
    check({k:hash_(f) for k,f in fonts.items()}==FONT_SHA,"wrong fonts")
    check(hash_(a.chromium.read_bytes())==PIN,"wrong Chromium")
    html=page()
    (a.output/"latin.html").write_bytes(html)
    obs,png=chromium(a.chromium,html,fonts)
    (a.output/"latin-chromium.png").write_bytes(png)
    report={"chromium_sha256":PIN,"document_sha256":hash_(html),"fonts":FONT_SHA,"chromium":obs}
    n=None
    if a.prior:
        report["prior"],previous=native(a.prior,paths,html,())
        report["prior"]["binary_sha256"]=hash_(a.prior.read_bytes())
        check(previous is None and any("UnsupportedText" in s for s in report["prior"]["stderr"]),"wrong v39 Latin baseline",report["prior"])
    if a.native:
        report["current"],svg=native(a.native,paths,html,a.native_extra)
        report["current"]["binary_sha256"]=hash_(a.native.read_bytes())
        if svg is not None:
            report["native_glyphs"]=verify_glyphs(svg,obs,fonts)
            n=raster(svg,a.output,a.rasterizer)
            masks={}
            for id,details in obs.items():
                cr=bbox(png,details["rect"]);zz=bbox(n,details["rect"])
                masks[id]={"chromium_bbox":cr,"native_bbox":zz,"native_minus_chromium":[j-i for i,j in zip(cr,zz,strict=True)]}
            report["ink_bounds"]=masks
        controls={}
        for name,bad in (("decomposed","Café Noël"),("bidi","Aא"),("emoji","A🙂")):
            controls[name],frame=native(a.native,paths,page(bad),a.native_extra)
            check(frame is None,"unsupported text must fail without output",name)
        report["guards"]=controls
    contact(a.output,(png,n))
    (a.output/"latin-proof.json").write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n")

if __name__=="__main__":
    main()
