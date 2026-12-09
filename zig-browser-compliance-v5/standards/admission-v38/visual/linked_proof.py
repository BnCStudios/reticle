"""Offline identical HTML/CSS pairs: static absence, color variables, and text."""
from __future__ import annotations

import argparse
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread
from xml.etree import ElementTree as ET

from PIL import Image, ImageChops, ImageDraw, ImageFont
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
VERSION="158.0.8127.107"
FONT_PIN={
 "400":"89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
 "700":"e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
}
W,H=530,262
DOC,STYLE="/field-notes","/field-notes.css"
ORIGIN="https://owned-field-notes.test"
NS="{http://www.w3.org/2000/svg}"
BASE="""html{background-color:#172d28}
body{margin:16px 24px;padding:16px;background-color:#f6efe1;color:#142d27;font-family:"Noto Sans";font-size:16px;font-weight:400;line-height:22px}
#edition{display:block;margin:0;padding:6px;background-color:#244b3c;color:#fff;font-size:15px;font-weight:700;line-height:20px}
h1{display:block;margin:12px 0 8px;font-size:24px;font-weight:700;line-height:30px}
#credit{display:block;margin:0;padding:8px;color:#142d27;background-color:#ecd7bb}
#notice{display:block;margin:16px 0 0;padding:6px;color:#142d27}
"""
ABBR="""abbr[title]{-webkit-text-decoration:underline dotted;text-decoration:underline dotted;cursor:help;-webkit-text-decoration-skip-ink:none;text-decoration-skip-ink:none}
"""
CHANNELS=""":root{--bs-link-color-rgb:13,110,253}
"""
RGB=CHANNELS+"""#credit{background-color:rgba(var(--bs-link-color-rgb),var(--bs-link-opacity,1));color:#fff}
"""
BLOCK=CHANNELS+"""#credit{color:rgba(var(--bs-link-color-rgb),var(--bs-link-opacity,1));text-decoration:underline;font-size:24px;line-height:1.2}
"""
LINK=CHANNELS+"""a{color:rgba(var(--bs-link-color-rgb),var(--bs-link-opacity,1));text-decoration:underline}
"""
DEFAULT='<div id=credit>Trail inspection confirmed</div>'
CASES={
 "absent-abbr":(ABBR,DEFAULT),
 "lexical-abbr-marker":(ABBR,'<div id=credit data-note="<AbBr">Trail inspection confirmed</div>'),
 "untitled-abbr":(ABBR,'<div id=credit><abbr id=probe>ETA</abbr> 14:30</div>'),
 "titled-abbr":(ABBR,'<div id=credit><abbr id=probe title="Estimated time of arrival">ETA</abbr> 14:30</div>'),
 "present-abbr-false-color":("abbr[title]{background-color:#174baf!important}"+ABBR,
                            '<div id=credit><abbr id=probe title="Local report">ETA</abbr> 14:30</div>'),
 "rgb-variable":(RGB,DEFAULT),
 "underlined-link":(LINK,'<div id=credit><a id=probe href="/trail-guide">West trail</a></div>'),
 "underlined-block":(BLOCK,'<p id=credit>ONE MORE</p>'),
 "control-block-none":(BLOCK.replace("text-decoration:underline","text-decoration:none"),'<p id=credit>ONE MORE</p>'),
 "guard-outline-intersection":(BLOCK,'<p id=credit>Reply today</p>'),
 "latin-text":("",'<div id=credit>Café fermé / Crème brûlée / São Paulo</div>'),
}
OBSERVE="""() => {
  const rect=e=>{const {x,y,width,height}=e.getBoundingClientRect();return {x,y,width,height};};
  const row=e=>{const c=getComputedStyle(e);return {text:e.textContent,tag:e.localName,rect:rect(e),
    background:c.backgroundColor,color:c.color,decoration:c.textDecorationLine,decorationStyle:c.textDecorationStyle,cursor:c.cursor};};
  return {title:document.title,abbrTitledCount:document.querySelectorAll('abbr[title]').length,
          rows:Object.fromEntries(['edition','headline','credit','notice','probe']
            .map(id=>[id,document.getElementById(id)]).filter(x=>x[1]).map(([k,e])=>[k,row(e)]))};
}"""
LOAD_FONTS="""async fonts=>{
 for(const [weight,data] of fonts){
  const face=new FontFace('Noto Sans','url(data:font/ttf;base64,'+data+') format("truetype")',{weight});
  document.fonts.add(await face.load());
 }
 await document.fonts.ready;
}"""


def hash_(raw):
    return hashlib.sha256(raw).hexdigest()


def check(ok,label,detail=None):
    if not ok:
        raise ValueError(f"{label}: {detail!r}")


def sources(name):
    css, body=CASES[name]
    sheet=(BASE+css).encode()
    sri=base64.b64encode(hashlib.sha384(sheet).digest()).decode()
    doc=('<!doctype html><html lang=en><head><meta charset=utf-8><title>Field Notes / Trail Desk</title>'
         f'<link rel=stylesheet href={STYLE} integrity="sha384-{sri}"></head>'
         '<body><div id=edition>FIELD NOTES / TRAIL DESK</div><h1 id=headline>West crossing bulletin</h1>'
         f'{body}<div id=notice>Operations desk / Wednesday afternoon</div></body></html>').encode()
    return doc,sheet


def chromium(browser,assets,fonts):
    with browser.new_context(offline=True,service_workers="block",device_scale_factor=1,
                             viewport={"width":W,"height":H}) as ctx:
        requests=[]
        def route(r):
            url,method=r.request.url,r.request.method
            path=url.removeprefix(ORIGIN)
            requests.append([method,url])
            if url.startswith(ORIGIN) and method=="GET" and path in assets:
                raw,kind=assets[path]
                r.fulfill(status=200,body=raw,content_type=kind+"; charset=utf-8")
            else:
                r.abort()
        ctx.route("**/*",route)
        page=ctx.new_page()
        check(page.goto(ORIGIN+DOC,timeout=8000).ok,"owned page failed")
        page.evaluate(LOAD_FONTS,[(w,base64.b64encode(b).decode()) for w,b in fonts.items()])
        record=page.evaluate(OBSERVE)
        cdp=ctx.new_cdp_session(page)
        cdp.send("DOM.enable"); cdp.send("CSS.enable")
        root=cdp.send("DOM.getDocument",{"depth":0})["root"]["nodeId"]
        for name in record["rows"]:
            node=cdp.send("DOM.querySelector",{"nodeId":root,"selector":"#"+name})["nodeId"]
            chosen=cdp.send("CSS.getPlatformFontsForNode",{"nodeId":node})["fonts"]
            if chosen:
                check(len(chosen)==1 and chosen[0]["isCustomFont"] and chosen[0]["familyName"]=="Noto Sans",
                      "untrusted Chromium font substituted",(name,chosen))
            record["rows"][name]["used_faces"]=chosen
        png=page.screenshot(timeout=8000)
        check(requests==[["GET",ORIGIN+DOC],["GET",ORIGIN+STYLE]],"unexpected offline request",requests)
    record["requests"]=requests
    return record,png


def native(exe,assets,fontpaths,extra):
    requests=[]
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_): pass
        def do_GET(self):
            requests.append(self.path)
            if self.path not in assets:
                self.send_error(404);return
            raw,kind=assets[self.path]
            self.send_response(200)
            self.send_header("Content-Type",kind+"; charset=utf-8")
            self.send_header("Content-Length",str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        worker=Thread(target=server.serve_forever,daemon=True)
        worker.start()
        try:
            cmd=[str(exe.resolve()),str(server.server_port),"--document-path",DOC,"--viewport",str(W),str(H),
                 "--certify-static","--fixed-first-frame","--standards-body-flow","--font-regular",str(fontpaths["400"].resolve()),
                 "--font-bold",str(fontpaths["700"].resolve()),*extra]
            result=subprocess.run(cmd,capture_output=True,timeout=15)
            repeat=subprocess.run(cmd,capture_output=True,timeout=15)
            check((result.returncode,result.stdout,result.stderr)==(repeat.returncode,repeat.stdout,repeat.stderr),"unstable native replay")
        finally:
            server.shutdown()
            worker.join()
    check(requests==[DOC,STYLE]*2,"unexpected native local request",requests)
    record={"exit":result.returncode,"stdout_bytes":len(result.stdout),"stderr":result.stderr.decode().splitlines(),
            "requests":requests}
    if result.returncode:
        check(result.returncode==1 and not result.stdout,"native failure was not atomic",record)
        return record,None
    check(not result.stderr,"successful native run emitted a diagnostic",record)
    frame=json.loads(result.stdout)
    record["certificate"]=frame["certificate"]
    check(record["certificate"]["document_sha256"]==hash_(assets[DOC][0]),"wrong document receipt")
    return record,frame["svg"]


def svg_facts(source):
    xml=ET.fromstring(source)
    groups={}
    for element in xml.iter():
        kind=element.get("data-kind")
        if kind:
            groups[kind]=groups.get(kind,0)+1
    glyphs=[e.attrib for e in xml.iter(NS+"use")]
    return {"paint_kinds":groups,"underlines":[e.attrib for e in xml.iter(NS+"rect") if e.get("data-kind")=="trusted-underline"],
            "glyph_references":[g.get("href") for g in glyphs],
            "paint_fills":sorted({e.get("fill") for e in xml.iter() if e.get("fill")})}


def raster(svg,inkscape):
    with TemporaryDirectory(prefix="linked-v38-") as directory:
        src,out=Path(directory)/"frame.svg",Path(directory)/"frame.png"
        src.write_text(svg)
        subprocess.run([inkscape,str(src),"--export-area-page",f"--export-width={W}",f"--export-height={H}",
                        f"--export-filename={out}"],check=True,capture_output=True,timeout=15)
        return out.read_bytes()


def pixels(png,geometry):
    with Image.open(BytesIO(png)) as src:
        im=src.convert("RGB")
        z=geometry["rows"]["credit"]["rect"]
        px=(int(z["x"]+z["width"]-10),int(z["y"]+z["height"]/2))
        return {"root":list(im.getpixel((2,2))),"body":list(im.getpixel((28,22))),"credit":list(im.getpixel(px))}


def assertions(case,observation):
    rows=observation["rows"]
    check(observation["title"]=="Field Notes / Trail Desk","wrong document")
    check(observation["abbrTitledCount"]==int(case in ("titled-abbr","present-abbr-false-color")),"wrong abbr target count")
    if case=="rgb-variable":
        check(rows["credit"]["background"]=="rgb(13, 110, 253)","wrong RGB variable result",rows["credit"])
    if case in ("titled-abbr","present-abbr-false-color"):
        check(rows["probe"]["decoration"]=="underline" and rows["probe"]["decorationStyle"]=="dotted","rule did not match title",rows["probe"])
    if case=="untitled-abbr":
        check(rows["probe"]["decoration"]=="none","untitled probe unexpectedly matched exact rule",rows["probe"])
    if case=="present-abbr-false-color":
        check(rows["probe"]["background"]=="rgb(23, 75, 175)","titled probe did not get extra paint",rows["probe"])
    if case in ("underlined-link","underlined-block","control-block-none","guard-outline-intersection"):
        expected="none" if case=="control-block-none" else "underline"
        proof=rows["probe"] if case=="underlined-link" else rows["credit"]
        check(proof["decoration"]==expected and proof["color"]=="rgb(13, 110, 253)","wrong underline paint",proof)


def contact(folder,rows,filename="linked-contact.png"):
    w=1100; h=103+len(rows)*(H+58)
    canvas=Image.new("RGB",(w,h),"#172d28")
    draw=ImageDraw.Draw(canvas)
    font=Path("/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf")
    def label(x,y,s,size=16,color="#f6efe1"):
        draw.text((x,y),s,font=ImageFont.truetype(font,size),fill=color)
    label(14,18,"FIELD NOTES / LINKED CASCADE",30)
    label(14,60,"Same SRI-bound stylesheet • actual offline captures • no synthesized native frames",16,"#c8dbc9")
    for ix,(case,row) in enumerate(rows.items()):
        y=99+ix*(H+58)
        label(14,y,case.replace("-"," ").upper(),18)
        for col,engine in enumerate(("chromium","native")):
            x=(14,554)[col]
            label(x,y+25,engine.upper(),12,"#c8dbc9")
            if engine=="native" and row.get("native",{}).get("exit")!=0:
                diag=row.get("native",{}).get("stderr",["native not run"])[-1]
                label(x,y+100,diag,14,"#f6cdb4")
                continue
            with Image.open(folder/f"{case}-{engine}.png") as im:
                canvas.paste(im.convert("RGB"),(x,y+46))
    canvas.save(folder/filename)



def underline_detail(folder,diff):
    if not all(engine in diff for engine in ("chromium","native")):
        return
    im=Image.new("RGB",(1020,402),"#172d28")
    draw=ImageDraw.Draw(im)
    font=Path("/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf")
    def label(x,y,s,size=16,color="#f6efe1"):
        draw.text((x,y),s,font=ImageFont.truetype(font,size),fill=color)
    label(17,17,"UNDERLINE / PIXEL DETAIL",28)
    label(17,53,"Same text and CSS in both engines; only text-decoration changes within each column.",15,"#c8dbc9")
    for column,engine in enumerate(("chromium","native")):
        x=17+column*503
        label(x,92,engine.upper(),18)
        stats=diff[engine]
        label(x,118,f"{stats['pixels_changed']} changed pixels  •  bbox {stats['ink_difference_bbox']}",14,"#c8dbc9")
        for row,key in enumerate(("underlined-block","control-block-none")):
            y=154+row*117
            label(x,y,"underline" if row==0 else "none",13,"#c8dbc9")
            with Image.open(folder/f"{key}-{engine}.png") as page:
                src=page.convert("RGB").crop((44,124,183,156))
                im.paste(src.resize((417,96),Image.Resampling.NEAREST),(x,y+21))
    im.save(folder/"underline-detail.png")


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--native",type=Path)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--inkscape",default="inkscape")
    p.add_argument("--regular",type=Path,default=Path("/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"))
    p.add_argument("--bold",type=Path,default=Path("/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"))
    p.add_argument("--cases",nargs="+",choices=tuple(CASES),default=tuple(CASES))
    p.add_argument("--native-extra",nargs=argparse.REMAINDER,default=[])
    a=p.parse_args()
    fonts={"400":a.regular,"700":a.bold}
    font_bytes={w:path.read_bytes() for w,path in fonts.items()}
    check({w:hash_(data) for w,data in font_bytes.items()}==FONT_PIN,"wrong fonts")
    check(hash_(a.chromium.read_bytes())==PIN,"wrong Chromium")
    a.output.mkdir(parents=True,exist_ok=True)
    report={"chromium_sha256":PIN,"native_sha256":hash_(a.native.read_bytes()) if a.native else None,
            "cases":{}}
    with sync_playwright() as pw,pw.chromium.launch(executable_path=str(a.chromium.resolve()),
                       chromium_sandbox=True,args=["--disable-background-networking"]) as browser:
        check(browser.version==VERSION,"wrong reference version",browser.version)
        for case in a.cases:
            doc,css=sources(case)
            assets={DOC:(doc,"text/html"),STYLE:(css,"text/css")}
            (a.output/f"{case}.html").write_bytes(doc)
            (a.output/f"{case}.css").write_bytes(css)
            observation,png=chromium(browser,assets,font_bytes)
            assertions(case,observation)
            observed=pixels(png,observation)
            (a.output/f"{case}-chromium.png").write_bytes(png)
            out={"document_sha256":hash_(doc),"stylesheet_sha256":hash_(css),"chromium":observation,
                 "chromium_selected_rgb":observed}
            if a.native:
                result,svg=native(a.native,assets,fonts,a.native_extra)
                out["native"]=result
                if svg:
                    native_png=raster(svg,a.inkscape)
                    (a.output/f"{case}-native.svg").write_text(svg)
                    (a.output/f"{case}-native.png").write_bytes(native_png)
                    out["native_svg"]=svg_facts(svg)
                    out["native_selected_rgb"]=pixels(native_png,observation)
                    out["selected_rgb_match"]=out["native_selected_rgb"]==observed
            report["cases"][case]=out
    if all(k in report["cases"] for k in ("underlined-block","control-block-none")):
        diff={}
        for engine in ("chromium","native"):
            if engine=="native" and any(report["cases"][k].get("native",{}).get("exit")!=0
                                        for k in ("underlined-block","control-block-none")):
                continue
            with Image.open(a.output/f"underlined-block-{engine}.png") as underline,Image.open(a.output/f"control-block-none-{engine}.png") as none:
                rgb=ImageChops.difference(underline.convert("RGB"),none.convert("RGB"))
                diff[engine]={"ink_difference_bbox":rgb.getbbox(),
                              "pixels_changed":sum(any(p) for p in getattr(rgb,"get_flattened_data",rgb.getdata)())}
            check(diff[engine]["pixels_changed"]>0,"paired underline vs no underline was invisible",engine)
        report["underline_only_picture_difference"]=diff
        underline_detail(a.output,diff)
    def case_state(k):
        return report["cases"].get(k,{}).get("native",{})
    absent=case_state("absent-abbr").get("certificate",{})
    if a.native:
        report["scoped_contract"]={
            "absent_abbr_rule_type_certificate":absent.get("rules_requiring_type_absence")==1
                                                and absent.get("rules_proven_absent")==1,
            "actual_or_lexically_ambiguous_abbr_atomic":all(
              case_state(k).get("exit")==1 and case_state(k).get("stdout_bytes")==0
              for k in ("lexical-abbr-marker","untitled-abbr","titled-abbr","present-abbr-false-color")),
            "rgb_variables_sample_match":report["cases"].get("rgb-variable",{}).get("selected_rgb_match",False),
            "underline_only_comes_from_native_stroke":(
              len(report["cases"].get("underlined-block",{}).get("native_svg",{}).get("underlines",[]))==1
              and not report["cases"].get("control-block-none",{}).get("native_svg",{}).get("underlines",[])
              and "native" in report.get("underline_only_picture_difference",{})),
            "intersecting_outline_refuses":any("UnsupportedTextDecorationInkSkip" in x
              for x in case_state("guard-outline-intersection").get("stderr",[])),
        }
    contact(a.output,report["cases"])
    focus={k:report["cases"][k] for k in ("absent-abbr","rgb-variable","underlined-block") if k in report["cases"]}
    if focus:
        contact(a.output,focus,"linked-showcase.png")
    (a.output/"linked-proof.json").write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n")

if __name__=="__main__":
    main()
