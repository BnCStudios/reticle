"""Run an owned multi-page flex/link navigation story with two rendering engines."""
from __future__ import annotations

import argparse
import base64
from contextlib import contextmanager
from hashlib import sha256,sha384
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from io import BytesIO
import json
import os
import select
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread
from time import monotonic
from xml.etree import ElementTree as ET

from PIL import Image,ImageDraw,ImageFont
from playwright.sync_api import sync_playwright

CHROMIUM="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
VERSION="158.0.8127.107"
FONT={
 "400":"89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
 "700":"e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
}
WIDTHS=(452,704)
HEIGHT=330
INDEX="/trail-desk"
DETAIL="/west-crossing"
EAST="/east-ridge"
NORTH="/north-station"
INDEX_CSS="/trail-desk.css"
DETAIL_CSS="/west-crossing.css"
EAST_CSS="/east-ridge.css"
NORTH_CSS="/north-station.css"
NS="{http://www.w3.org/2000/svg}"
VISIBLE_STATES=("open","visit","back","forward")
TARGETS=("mast","title","cards","west","east","north","notes","status","return")
ROUTES={
    INDEX:INDEX_CSS,
    DETAIL:DETAIL_CSS,
    EAST:EAST_CSS,
    NORTH:NORTH_CSS,
}
COMMON="""html{background-color:#18322b}
body{margin:18px 22px;padding:14px;background-color:#f6efe1;color:#18322b;font-family:"Noto Sans";font-size:16px;font-weight:400;line-height:22px}
#mast{display:block;margin:0;padding:7px;background-color:#214f3e;color:#fff;font-size:15px;font-weight:700;line-height:20px}
#title{display:block;margin:12px 0 9px;font-size:25px;font-weight:700;line-height:32px}
#notes{display:block;margin:16px 0 0;padding:6px;color:#324f41}
"""
HOME_CSS=COMMON+"""#cards{display:flex;flex-direction:row;flex-wrap:wrap;justify-content:start;align-items:start;gap:12px;background-color:#ded5be}
a{display:block;width:132px;height:49px;margin:0;padding:8px;color:#fff;text-decoration:none}
#west{background-color:#285948}
#east{background-color:#466981}
#north{background-color:#915039}
"""
VISIT_CSS=COMMON+"""#status{display:block;margin:0;padding:9px;background-color:#b9d8bf;color:#18322b}
#return{display:block;width:132px;height:30px;margin:12px 0 0;padding:8px;color:#fff;background-color:#285948;text-decoration:none}
"""
HOME_MARKUP="""<div id=mast>FIELD NOTES / TRAIL DESK</div><h1 id=title>Crossing reports</h1><div id=cards><a id=west href="/west-crossing">West crossing</a><a id=east href="east-ridge">East ridge</a><a id=north href="/north-station">North station</a></div><div id=notes>Wednesday operations bulletin</div>"""

OBSERVE="""ids=>{
 const measure=e=>{
   const {x,y,width,height}=e.getBoundingClientRect(), c=getComputedStyle(e);
   return {rect:{x,y,width,height},text: e.textContent,tag:e.localName,background:c.backgroundColor,
           color:c.color,display:c.display,href:e.getAttribute('href')};};
 return {path:location.pathname,title:document.title,body:measure(document.body),
         boxes:Object.fromEntries(ids.map(id=>[id,document.getElementById(id)]).filter(x=>x[1]).map(([k,e])=>[k,measure(e)]))};
}"""
LOAD_FONTS="""async fonts=>{
 for(const [weight,data] of fonts){
   const f=new FontFace('Noto Sans','url(data:font/ttf;base64,'+data+') format("truetype")',{weight});
   document.fonts.add(await f.load());
 }
 await document.fonts.ready;
}"""


def require(ok,message,detail=None):
    if not ok:
        raise ValueError(f"{message}: {detail!r}")


def hash_(data):
    return sha256(data).hexdigest()


def page(title,style,css,markup):
    css=css.encode()
    sri=base64.b64encode(sha384(css).digest()).decode()
    html=(f'<!doctype html><html lang=en><head><meta charset=utf-8><title>{title}</title>'
          f'<link rel=stylesheet href="{style}" integrity="sha384-{sri}"></head><body>{markup}</body></html>').encode()
    return html,css


def resources():
    files={}
    def add(path,title,css,markup):
        style=ROUTES[path]
        html,css=page(title,style,css,markup)
        files[path]=(html,"text/html")
        files[style]=(css,"text/css")
    add(INDEX,"Field Notes / Crossing reports",HOME_CSS,HOME_MARKUP)
    for path,title,status in ((DETAIL,"West crossing","Crossing open / use the marked approach"),
                              (EAST,"East ridge","North span closed / survey in progress"),
                              (NORTH,"North station","Station staffed / radio on channel two")):
        markup=(f'<div id=mast>FIELD NOTES / TRAIL DESK</div><h1 id=title>{title}</h1>'
                f'<div id=status>{status}</div><a id=return href="{INDEX}">Trail desk</a>'
                '<div id=notes>Dispatch verified / Wednesday</div>')
        theme=VISIT_CSS+{DETAIL:"#notes{color:#2d6948}",EAST:"#notes{color:#2d5469}",
                         NORTH:"#notes{color:#713f31}"}[path]
        add(path,"Field Notes / "+title,theme,markup)
    return files


@contextmanager
def loopback(files):
    requests=[]
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_): pass
        def do_GET(self):
            requests.append(["GET",self.path])
            if self.path not in files:
                self.send_error(404);return
            raw,kind=files[self.path]
            self.send_response(200)
            self.send_header("Content-Type",kind+"; charset=utf-8")
            self.send_header("Content-Length",str(len(raw)))
            self.send_header("Cache-Control","no-store")
            self.end_headers()
            self.wfile.write(raw)
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        worker=Thread(target=server.serve_forever,daemon=True)
        worker.start()
        try:
            yield server.server_port,requests
        finally:
            server.shutdown()
            worker.join()


def expected_pairs(path):
    return [["GET",path],["GET",ROUTES[path]]]


def root_png(png):
    with Image.open(BytesIO(png)) as im:
        return im.size


def chromium_span(browser,width,fonts,files,destination):
    with loopback(files) as (port,hits), browser.new_context(
        service_workers="block",device_scale_factor=1,
        viewport={"width":width,"height":HEIGHT},
    ) as cx:
        base=f"http://127.0.0.1:{port}"
        attempted=[]
        def route(r):
            url,method=r.request.url,r.request.method
            path=url.removeprefix(base)
            if method=="GET" and url.startswith(base+"/") and path in files:
                r.continue_()
            else:
                attempted.append([method,url]);r.abort()
        cx.route("**/*",route)
        p=cx.new_page()
        cdp=cx.new_cdp_session(p)
        cdp.send("DOM.enable"); cdp.send("CSS.enable")
        # Real user action and browser history; no synthetic call to click() in a web script.
        def capture():
            p.evaluate(LOAD_FONTS,[(name,base64.b64encode(raw).decode()) for name,raw in fonts.items()])
            observation=p.evaluate(OBSERVE,TARGETS)
            doc=cdp.send("DOM.getDocument",{"depth":0})["root"]["nodeId"]
            for name,box in observation["boxes"].items():
                if name=="cards":
                    continue
                node=cdp.send("DOM.querySelector",{"nodeId":doc,"selector":"#"+name})["nodeId"]
                faces=cdp.send("CSS.getPlatformFontsForNode",{"nodeId":node})["fonts"]
                expected="NotoSans-Bold" if name in ("mast","title") else "NotoSans-Regular"
                require(len(faces)==1 and faces[0]["isCustomFont"] and faces[0]["postScriptName"]==expected,
                        "Chromium fonts were substituted",(name,faces))
                box["actual_face"]=expected
            shot=p.screenshot(timeout=8000)
            require(root_png(shot)==(width,HEIGHT),"wrong Chromium frame dimensions")
            return observation,shot
        require(p.goto(base+INDEX,wait_until="load",timeout=9000).ok,"index navigation failed")
        opening,first=capture()
        selected={DETAIL:"west",EAST:"east",NORTH:"north"}[destination]
        west=opening["boxes"]["west"]["rect"]
        gap_x,gap_y=int(west["x"]+west["width"]+6),int(west["y"]+west["height"]//2)
        require(p.evaluate("([x,y])=>document.elementFromPoint(x,y)?.id==='cards'",[gap_x,gap_y]),
                "Chromium card-gap probe hits unexpected element",(gap_x,gap_y))
        before_gap=hits[:]
        p.mouse.click(gap_x,gap_y)
        require(p.url==base+INDEX and hits==before_gap,"gap pointer unexpectedly navigated Chromium")
        target=p.locator("#"+selected)
        require(target.evaluate("e=>new URL(e.href).pathname")==destination,"link mapped to wrong path")
        r=opening["boxes"][selected]["rect"]
        x,y=int(r["x"]+r["width"]//2),int(r["y"]+r["height"]//2)
        require(p.evaluate("([x,y,id])=>document.elementFromPoint(x,y)?.id===id",[x,y,selected]),
                "Chromium click point is occluded",(selected,x,y))
        p.mouse.click(x,y,delay=25)
        p.wait_for_url(base+destination,timeout=9000,wait_until="load")
        detail,entered=capture()
        p.go_back(timeout=9000,wait_until="load")
        p.wait_for_url(base+INDEX,timeout=9000)
        restored,back=capture()
        require(opening==restored,"Chromium Back observables did not exactly restore")
        require(first==back,"Chromium Back raster did not exactly restore")
        after_back=len(hits)
        require(hits[:4]==expected_pairs(INDEX)+expected_pairs(destination),"wrong Chromium GET sequence",hits)
        require(hits[4:] in ([],expected_pairs(INDEX)),"unexpected Chromium Back requests",hits)
        p.go_forward(timeout=9000,wait_until="load")
        p.wait_for_url(base+destination,timeout=9000)
        revisited,forward=capture()
        require(detail==revisited and entered==forward,"Chromium Forward did not exactly restore")
        require(hits[after_back:] in ([],expected_pairs(destination)),"unexpected Chromium Forward requests",hits)
        require(not attempted,"Chromium attempted requests outside the private fixture",attempted)
        return {"states":[opening,detail,restored,revisited],"requests":hits,"back_exact_raster":True,
                "forward_exact_raster":True,"gap_click":{"x":gap_x,"y":gap_y,"navigation":False},
                "activation":{"mode":"real-pointer","x":x,"y":y,"element":selected}},[first,entered,back,forward]


def reference_invariants(details,width,path):
    index,next_,back,forward=details["states"]
    require([s["path"] for s in (index,next_,back,forward)]==[INDEX,path,INDEX,path],"Chrome path sequence")
    cards=index["boxes"]["cards"]
    cs=[index["boxes"][k] for k in ("west","east","north")]
    require(cards["display"]=="flex","real CSS did not produce flex container",cards)
    require([c["href"] for c in cs]==[DETAIL,"east-ridge",NORTH],"wrong hrefs")
    rects=[c["rect"] for c in cs]
    for a,b in zip(rects,rects[1:]):
        if a["y"]==b["y"]:
            require(b["x"]==a["x"]+a["width"]+12,"wrong column flex gap",rects)
        else:
            require(b["x"]==rects[0]["x"] and b["y"]==a["y"]+a["height"]+12,
                    "wrong row flex gap",rects)
    require(len({r["y"] for r in rects})==(2 if width==WIDTHS[0] else 1),"wrong number of rows",rects)
    require(all(r["x"]+r["width"]<=width for r in rects),"flex clips a card",rects)
    require(next_["boxes"]["status"]["display"]=="block" and "cards" not in next_["boxes"],"wrong destination content")



def read_reply(process, buffer, timeout=12):
    deadline=monotonic()+timeout
    while b"\n" not in buffer:
        left=deadline-monotonic()
        if left<=0 or not select.select([process.stdout],[],[],left)[0]:
            raise TimeoutError("timed out waiting for native NDJSON response")
        chunk=os.read(process.stdout.fileno(),65536)
        if not chunk:
            raise RuntimeError(f"native response ended early: {process.stderr.read().decode(errors='replace')}")
        buffer.extend(chunk)
        require(len(buffer)<2_000_000,"native response exceeded harness cap")
    offset=buffer.index(b"\n")
    raw=bytes(buffer[:offset])
    del buffer[:offset+1]
    return json.loads(raw)


def view_check(envelope,revision,path,files,width,history):
    require(("error" not in envelope and envelope.get("revision")==revision and envelope.get("path")==path),
            "unexpected native transition",{k:v for k,v in envelope.items() if k!="frame"})
    require((envelope.get("back"),envelope.get("forward"))==history,"native history affordance wrong",
            {k:v for k,v in envelope.items() if k!="frame"})
    frame=envelope["frame"]
    require(frame["viewport"]=={"width":width,"height":HEIGHT},"native wrong viewport",frame["viewport"])
    require(frame["certificate"]["document_sha256"]==hash_(files[path][0]),"document receipt changed")
    return frame


def native_journey(exe,width,fontpaths,files,destination,reference,extra=(),use_pointer=False):
    with loopback(files) as (port,requests), subprocess.Popen([
        str(exe.resolve()),str(port),"--document-path",INDEX,"--local-journey","--viewport",str(width),str(HEIGHT),
        "--font-regular",str(fontpaths["400"].resolve()),"--font-bold",str(fontpaths["700"].resolve()),*extra
    ],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,bufsize=0) as process:
        pending=bytearray()
        transcript=[]
        def read():
            result=read_reply(process,pending)
            transcript.append({k:v for k,v in result.items() if k!="frame"})
            return result
        def send(command,revision=None,**extra):
            message={"command":command,**extra}
            if revision is not None:
                message["revision"]=revision
            process.stdin.write(json.dumps(message,separators=(",",":")).encode()+b"\n")
            return read()
        def stale(revision,id,current,path):
            before=requests[:]
            result=send("activate",revision,id=id)
            require(result.get("error")=="StaleRevision" and result.get("revision")==current
                    and result.get("path")==path and "frame" not in result,"stale token was not rejected atomically",result)
            require(requests==before,"stale token triggered network I/O",requests)
        try:
            opened=view_check(read(),1,INDEX,files,width,(False,False))
            require(requests==expected_pairs(INDEX),"unexpected opening requests",requests)
            labels={DETAIL:"West crossing",EAST:"East ridge",NORTH:"North station"}
            candidates=[x for x in opened["actions"] if x["name"]==labels[destination]]
            require(len(candidates)==1,"cannot resolve intended native card",opened["actions"])
            issued=candidates[0]
            link=next(box for box in reference["states"][0]["boxes"].values() if box["text"]==labels[destination])
            require(issued["rect"]==link["rect"],"native pointer rect differs from actual Chromium link",issued)
            if use_pointer:
                r=issued["rect"]
                x,y=r["x"]+r["width"]//2,r["y"]+r["height"]//2
                require((x,y)==(reference["activation"]["x"],reference["activation"]["y"]),
                        "pointer coordinates do not match actual Chromium click")
                gap={k:reference["gap_click"][k] for k in ("x","y")}
                before_gap=requests[:]
                gap_reply=send("click",1,**gap)
                require(gap_reply.get("error")=="NoNavigationHit"
                        and gap_reply.get("revision")==1 and gap_reply.get("path")==INDEX and "frame" not in gap_reply,
                        "native empty-point click did not fail closed",gap_reply)
                require(requests==before_gap,"empty-point click performed I/O",requests)
                result=send("click",1,x=x,y=y)
                activation={"mode":"pointer","x":x,"y":y,"matching_rect":r,"gap_no_io":True,"gap_reply":gap_reply}
            else:
                result=send("activate",1,id=issued["id"])
                activation={"mode":"semantic","id":issued["id"],"matching_rect":issued["rect"]}
            current=view_check(result,2,destination,files,width,(True,False))
            require(requests==expected_pairs(INDEX)+expected_pairs(destination),"native destination request sequence",requests)
            # Reusing an old action token cannot commit or do any network I/O,
            # even after restoring the document that originally issued its ID.
            stale(1,issued["id"],2,destination)
            require(view_check(send("current"),2,destination,files,width,(True,False))==current,
                    "stale action changed current native frame")
            restored=view_check(send("back",2),3,INDEX,files,width,(False,True))
            stale(1,issued["id"],3,INDEX)
            if use_pointer:
                before_pointer=requests[:]
                old_pointer=send("click",1,x=activation["x"],y=activation["y"])
                require(old_pointer=={"error":"StaleRevision","revision":3,"path":INDEX}
                        and requests==before_pointer,"stale coordinate did not preserve restored state",old_pointer)
            require(view_check(send("current"),3,INDEX,files,width,(False,True))==restored,
                    "stale action changed restored native frame")
            again=view_check(send("forward",3),4,destination,files,width,(True,False))
            last=view_check(send("back",4),5,INDEX,files,width,(False,True))
            require(opened["svg"]==restored["svg"]==last["svg"],"native Back changed full SVG output")
            require(current["svg"]==again["svg"],"native Forward changed full SVG output")
            for first,repeat in ((opened,restored),(opened,last),(current,again)):
                require(first["certificate"]==repeat["certificate"],"native history receipt changed")
                require(first["actions"]==repeat["actions"],"native history action surface changed within restored page")
            require(requests==expected_pairs(INDEX)+expected_pairs(destination),"history restored via unexpected refetch",requests)
            process.stdin.close()
            require(process.wait(timeout=5)==0,"native did not end cleanly")
            require(not pending and not process.stdout.read(),"unexpected trailing protocol bytes")
            require(not process.stderr.read(),"unexpected native stderr")
        finally:
            if process.poll() is None:
                process.kill()
        return {"transcript":transcript,"requests":requests,"restored_exact_svg":True,"forward_exact_svg":True,
                "restored_exact_receipt":True,"stale_errors":2+int(use_pointer),"activation":activation,"actions":opened["actions"],
                "destination_actions":current["actions"]},[opened,current,restored,again]


def raster(source,width,tool):
    with TemporaryDirectory(prefix="linked-nav-v39-") as folder:
        src,out=Path(folder)/"frame.svg",Path(folder)/"frame.png"
        src.write_text(source)
        subprocess.run([tool,str(src),"--export-area-page",f"--export-width={width}",f"--export-height={HEIGHT}",
                        f"--export-filename={out}"],check=True,capture_output=True,timeout=15)
        png=out.read_bytes()
        require(root_png(png)==(width,HEIGHT),"native raster size drift")
        return png


def rgb(color):
    return tuple(int(channel) for channel in color.removeprefix("rgb(").removesuffix(")").split(","))


def measurements(frame,ch_observation,cp,np):
    canvas=ET.fromstring(frame["svg"])
    fills=[(e.attrib.get("fill"),e.attrib) for e in canvas.iter(NS+"rect")]
    checks={}
    with Image.open(BytesIO(cp)) as chrome,Image.open(BytesIO(np)) as native:
        c,n=chrome.convert("RGB"),native.convert("RGB")
        for key,data in ch_observation["boxes"].items():
            if not data["background"].startswith("rgb("):
                continue
            rect=data["rect"]
            x=round(rect["x"]+rect["width"])-3
            y=round(rect["y"])+3
            expected=rgb(data["background"])
            hex_="#"+"".join(f"{ch:02x}" for ch in expected)
            require(c.getpixel((x,y))==expected,"Chromium pocket lacks color",(key,(x,y),c.getpixel((x,y))))
            candidate=[{k:float(attr[k]) for k in ("x","y","width","height")} for color,attr in fills
                       if color==hex_ and all(k in attr for k in ("x","y","width","height"))]
            checks[key]={"native_geometry_match":any(all(abs(r[k]-rect[k])<0.033 for k in rect) for r in candidate),
                         "pixel":(x,y),"rgb":expected,"native_rgb":n.getpixel((x,y))}
    links={data["text"]:data for data in ch_observation["boxes"].values() if data["tag"]=="a"}
    actions={a["name"]:a for a in frame["actions"]}
    require(actions.keys()==links.keys(),"native action map not equal to actual visible links",(actions,links))
    for label,action in actions.items():
        require(action["rect"]==links[label]["rect"],"action hit rectangle does not match Chrome",(action,links[label]))
        require(action["href"]==links[label]["href"],"action's marked href disagrees with exact Chrome DOM attribute",
                (action,links[label]))
    require(all(all((r["native_geometry_match"],r["rgb"]==r["native_rgb"])) for r in checks.values()),
            "paint geometry/RGB mismatch",checks)
    return {"checked_paint":checks,"matching_link_hits":len(actions),"document_receipt":frame["certificate"]}


def source_export(folder,files):
    for path,(data,kind) in files.items():
        dst=folder/(path.lstrip("/") if kind=="text/css" else path.lstrip("/")+".html")
        dst.write_bytes(data)


def sheet(folder,overview):
    frame_w=500;frame_h=196;px=20
    w=2*frame_w+3*px;h=92+len(overview)*len(VISIBLE_STATES)*(frame_h+72)
    picture=Image.new("RGB",(w,h),"#172d28")
    d=ImageDraw.Draw(picture)
    def heading(x,y,s,size,color="#f6efe1"):
        font=ImageFont.truetype("/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",size)
        d.text((x,y),s,font=font,fill=color)
    heading(px,16,"FIELD NOTES / LINKED NAVIGATION",30)
    heading(px,58,"Same loopback documents • actual flex layout • four visible history states",15,"#cfe1d0")
    for block,(width,meta) in enumerate(overview.items()):
        for row,state in enumerate(VISIBLE_STATES):
            y=92+(block*len(VISIBLE_STATES)+row)*(frame_h+72)
            heading(px,y,f"{width} PX  /  {state.upper()}  /  {meta[state]}",17)
            for col,engine in enumerate(("chromium","native")):
                x=px+col*(frame_w+px)
                heading(x,y+29,engine.upper(),12,"#cfe1d0")
                name=folder/f"{width}-{state}-{engine}.png"
                if name.exists():
                    with Image.open(name) as raw:
                        panel=raw.convert("RGB")
                        panel.thumbnail((frame_w,frame_h),Image.Resampling.LANCZOS)
                        picture.paste(panel,(x,y+50))
                else:
                    heading(x,y+85,"No native capture in this run",15,"#e9bfa8")
    picture.save(folder/"navigation-contact.png")


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--native",type=Path)
    p.add_argument("--inkscape",default="inkscape")
    p.add_argument("--semantic-only",action="store_true",help="compatibility probe for candidate builds without coordinate click support")
    p.add_argument("--native-extra",nargs=argparse.REMAINDER,default=[])
    p.add_argument("--regular",type=Path,default=Path("/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"))
    p.add_argument("--bold",type=Path,default=Path("/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"))
    a=p.parse_args()
    fontpaths={"400":a.regular,"700":a.bold}
    fonts={w:path.read_bytes() for w,path in fontpaths.items()}
    require({k:hash_(v) for k,v in fonts.items()}==FONT,"wrong font bytes")
    require(hash_(a.chromium.read_bytes())==CHROMIUM,"wrong Chromium SHA")
    files=resources()
    a.output.mkdir(parents=True,exist_ok=True)
    source_export(a.output,files)
    results={}
    with sync_playwright() as pw,pw.chromium.launch(executable_path=str(a.chromium.resolve()),
             chromium_sandbox=True,args=["--disable-background-networking","--no-proxy-server"]) as browser:
        require(browser.version==VERSION,"wrong Chromium version",browser.version)
        for width,path in zip(WIDTHS,(DETAIL,EAST),strict=True):
            report,images=chromium_span(browser,width,fonts,files,path)
            reference_invariants(report,width,path)
            for name,png in zip(VISIBLE_STATES,images,strict=True):
                (a.output/f"{width}-{name}-chromium.png").write_bytes(png)
            results[width]={"chromium":report}
            if a.native:
                native,frames=native_journey(a.native,width,fontpaths,files,path,report,a.native_extra,
                                             use_pointer=width==WIDTHS[0] and not a.semantic_only)
                comparisons=[]
                native_images=[]
                for name,frame,cp,ch in zip(VISIBLE_STATES,frames,images,report["states"],strict=True):
                    png=raster(frame["svg"],width,a.inkscape)
                    measurements_found=measurements(frame,ch,cp,png)
                    comparisons.append(measurements_found)
                    (a.output/f"{width}-{name}-native.svg").write_text(frame["svg"])
                    (a.output/f"{width}-{name}-native.png").write_bytes(png)
                    native_images.append(png)
                require(native_images[0]==native_images[2],"native Back changed emitted PNG")
                require(native_images[1]==native_images[3],"native Forward changed emitted PNG")
                results[width]["native"]=native
                results[width]["comparisons"]=comparisons
    sheet(a.output,{width:dict(zip(VISIBLE_STATES,[s["path"] for s in r["chromium"]["states"]],strict=True))
                     for width,r in results.items()})
    evidence={"chromium_sha256":CHROMIUM,"native_sha256":hash_(a.native.read_bytes()) if a.native else None,"resources":{n:hash_(raw) for n,(raw,_) in files.items()},"widths":results}
    (a.output/"linked-navigation.json").write_text(json.dumps(evidence,indent=2)+"\n")


if __name__=="__main__":
    main()
