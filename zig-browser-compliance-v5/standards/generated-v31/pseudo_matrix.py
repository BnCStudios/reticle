"""Frozen Bootstrap caret differential and owned selector/policy controls."""
import argparse
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
from pathlib import Path
import json
import subprocess
from threading import Thread
from xml.etree import ElementTree
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
ORIGIN="https://getbootstrap.com"
DASH="/docs/5.3/examples/dashboard/"
ROUTES={
    DASH:("new-dashboard.html","text/html","d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"),
    "/docs/5.3/dist/css/bootstrap.min.css":("bootstrap.min.css","text/css","9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"),
    DASH+"dashboard.css":("dashboard.css","text/css","36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d"),
}
SELECTORS={"theme":"#bd-theme","week":".btn-outline-secondary.dropdown-toggle"}
OVERRIDES={"exact":"","content-none":".dropdown-toggle::after{content:none!important}","display-none":".dropdown-toggle::after{display:none!important}"}
RGB="rgb(18, 52, 86)"
OWNED={
    "ordinary-admits-rule": ("*,::after,::before{box-sizing:border-box}","<button id='target'>Control</button>",False),
    "nonmatching-origin-not-generated": (".missing::after{content:'Visible'}","<button id='target'>Control</button>",False),
    "no-content-not-generated": ("button::after{color:#ff0000}","<button id='target'>Control</button>",False),
    "display-none-not-generated": ("button::after{content:'Visible';display:none}","<button id='target'>Control</button>",False),
    "content-none-last-wins": ("button::after{content:'Visible'}button::after{content:none}","<button id='target'>Control</button>",False),
    "hidden-tree-not-generated": ("section{display:none}.hidden::before{content:'Visible'}","<section><button class='hidden'>Hidden</button></section><button id='target'>Control</button>",False),
    "origin-selector-not-a-pseudo-node": ("button::after{content:none;color:#ff0000}","<button id='target'>Control</button>",False),
    "active-after-text": ("button::after{content:'Visible'}","<button id='target'>Control</button>",True),
    "active-before-text": ("button::before{content:'Visible'}","<button id='target'>Control</button>",True),
    "active-empty-bordered": ("button::after{content:'';display:inline-block;border-top:4px solid #00a123}","<button id='target'>Control</button>",True),
}
OWNED_BASE="button{display:block;width:140px;height:30px;padding:0;border-width:0;background:#123456;color:#fff}"
BLOCKS={
    "generated-before": (".host::before{display:block;content:'';width:32px;height:8px;background-color:#aa5511}",
        { "::before":"#aa5511"}),
    "generated-after": (".host::after{display:block;content:'';width:48px;height:10px;background-color:#117755}",
        {"::after":"#117755"}),
    "generated-both": (".host::before{display:block;content:'';width:32px;height:8px;background-color:#aa5511}"
        ".host::after{display:block;content:'';width:48px;height:10px;background-color:#117755}",
        {"::before":"#aa5511","::after":"#117755"}),
}
FLOAT_GEOM="""selector=>{
 const e=document.querySelector(selector);
 const r=e.getBoundingClientRect();
 const center={x:r.x+r.width/2,y:r.y+r.height/2};
 const hits=(x,y)=>document.elementFromPoint(x,y)?.closest('button')===e;
 const s=getComputedStyle(e,'::after');
 const walk=document.createTreeWalker(e,NodeFilter.SHOW_TEXT);
 const labels=[], clippedLabelRanges=[];
 let text;
 while(text=walk.nextNode()){
   if(!text.textContent.trim())continue;
   const range=new Range();range.selectNodeContents(text);
   let clipped=false;
   for(let a=text.parentElement;a&&a!==e;a=a.parentElement){
      const css=getComputedStyle(a);
      if(css.clip!=='auto'||css.clipPath!=='none'||css.visibility!=='visible'){clipped=true;break;}
   }
   for(const q of range.getClientRects())if(q.width&&q.height)
     (clipped?clippedLabelRanges:labels).push([q.x,q.y,q.width,q.height]);
 }
 const svg=e.querySelector('svg');
 const icon=svg?.getBoundingClientRect();
 return {button:[r.x,r.y,r.width,r.height],labels,clippedLabelRanges,icon:icon?[icon.x,icon.y,icon.width,icon.height]:null,
  center_hits_button:hits(center.x,center.y),
  after:{display:s.display,content:s.content,border_top:s.borderTopWidth,border_left:s.borderLeftWidth}};
}"""
OWNED_OBSERVE="""()=>{
 const e=document.querySelector('#target'),r=e.getBoundingClientRect();
 const active=[];
 for(const o of document.querySelectorAll('button')){
   if(!o.getClientRects().length)continue;
   for(const pseudo of ['::before','::after']){
      const s=getComputedStyle(o,pseudo);
      if(s.display!=='none'&&s.content!=='none'&&s.content!=='normal')active.push(pseudo);
   }
 }
 return {rect:[r.x,r.y,r.width,r.height],bg:getComputedStyle(e).backgroundColor,
 hit:document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)?.closest('button')===e,active};
}"""

def sha(b): return sha256(b).hexdigest()

def pseudo_rect(cdp, selector, which="after"):
    d=cdp.send("DOM.getDocument",{"depth":1})["root"]["nodeId"]
    node=cdp.send("DOM.querySelector",{"nodeId":d,"selector":selector})["nodeId"]
    desc=cdp.send("DOM.describeNode",{"nodeId":node,"depth":1})["node"]
    found=[p for p in desc.get("pseudoElements",[]) if p.get("pseudoType")==which]
    if not found:
        return None
    quad=cdp.send("DOM.getBoxModel",{"backendNodeId":found[0]["backendNodeId"]})["model"]["border"]
    xs,ys=quad[::2],quad[1::2]
    return [min(xs),min(ys),max(xs)-min(xs),max(ys)-min(ys)]

def crop(img, caret):
    x,y,w,h=caret
    x0,y0=int(x)-3,int(y)-3
    return img.crop((x0,y0,int(x+w)+4,int(y+h)+4)).convert("RGB")

def bootstrap(browser, routes, width):
    baseline=None
    rows={}
    for name,extra in OVERRIDES.items():
        ctx=browser.new_context(offline=True,java_script_enabled=False,color_scheme="light",device_scale_factor=1,
            service_workers="block",viewport={"width":width,"height":800})
        hits=[]
        def route(r):
            item=routes.get(r.request.url)
            if item is None: r.abort()
            else:
                hits.append(r.request.url)
                payload=item[0]
                if extra and r.request.url==ORIGIN+DASH:
                    payload=payload.replace(b"</head>",b"<style>"+extra.encode()+b"</style></head>",1)
                r.fulfill(status=200,body=payload,content_type=item[1]+"; charset=UTF-8")
        ctx.route("**/*",route)
        page=ctx.new_page()
        assert page.goto(ORIGIN+DASH,wait_until="load",timeout=6000).ok
        assert set(hits)==set(routes)
        cdp=ctx.new_cdp_session(page)
        cdp.send("DOM.enable")
        landmark={}
        for key,selector in SELECTORS.items():
            data=page.evaluate(FLOAT_GEOM,selector)
            data["after_border_box"]=pseudo_rect(cdp,selector)
            assert data["center_hits_button"], (name,key,data)
            if not extra:
                assert data["after"]["content"]=='""' and data["after_border_box"][2:]==[8,4], data
            else:
                assert data["after_border_box"] is None,(name,key,data)
            landmark[key]=data
        screenshot=Image.open(BytesIO(page.screenshot(timeout=6000)))
        if baseline is None:
            baseline={k:dict(caret=d["after_border_box"],image=crop(screenshot,d["after_border_box"])) for k,d in landmark.items()}
        for key,selector in SELECTORS.items():
            x,y,w,h=baseline[key]["caret"]
            data=landmark[key]
            data["baseline_caret_point_hits_button"]=page.evaluate(
                "([s,x,y])=>document.elementFromPoint(x,y)?.closest('button')===document.querySelector(s)",[selector,x+w/2,y+h/2])
            assert data["baseline_caret_point_hits_button"],(name,key,data)
            pic=crop(screenshot,baseline[key]["caret"])
            diff=ImageChops.difference(pic,baseline[key]["image"])
            data["crop_rgb_sha256"]=sha(pic.tobytes())
            data["crop_size"]=list(pic.size)
            data["pixels_changed_vs_exact"]=sum(p!=(0,0,0) for p in diff.get_flattened_data())
            if extra: assert data["pixels_changed_vs_exact"]>0,(name,key,data)
        rows[name]=landmark
        ctx.close()
    return dict(width=width,height=800,lanes=rows)

def native_result(proc):
    if proc.returncode:
        return dict(returncode=proc.returncode,reason=proc.stderr.decode(errors="replace").strip(),stdout_bytes=len(proc.stdout))
    output=json.loads(proc.stdout)
    fills={el.get("fill") for el in ElementTree.fromstring(output["svg"]).iter()}
    actions=output.get("actions",[])
    rects={}
    for el in ElementTree.fromstring(output["svg"]).iter():
        color=el.get("fill")
        if color and el.tag.endswith("}rect") and all(k in el.attrib for k in ("x","y","width","height")):
            rects.setdefault(color.lower(),[]).append([float(el.get(k)) for k in ("x","y","width","height")])
    return dict(rects=rects,returncode=0,own_fill="#123456" in fills,svg_sha256=sha(output["svg"].encode()),actions=actions)

def native_dash(native,routes):
    hits=[]
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_): pass
        def do_GET(self):
            hits.append(self.path)
            item=routes.get(ORIGIN+self.path)
            if item is None: self.send_error(404);return
            body,kind=item
            self.send_response(200)
            self.send_header("Content-Type",kind+"; charset=UTF-8")
            self.send_header("Content-Length",str(len(body)))
            self.end_headers()
            self.wfile.write(body)
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        thread=Thread(target=server.serve_forever,daemon=True); thread.start()
        try:
            proc=subprocess.run([str(native),str(server.server_port),"--document-path",DASH,"--viewport","1280","800","--certify-static"],
                     capture_output=True,timeout=8)
        finally:
            server.shutdown();thread.join()
    return dict(requests=hits,**native_result(proc))

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("chromium","dashboard","output","native"):
        p.add_argument("--"+k,type=lambda s:Path(s).resolve(),required=k!="native")
    a=p.parse_args()
    assert sha(a.chromium.read_bytes())==PIN
    routes={}
    for path,(name,kind,expected) in ROUTES.items():
        body=(a.dashboard/name).read_bytes()
        assert sha(body)==expected
        routes[ORIGIN+path]=(body,kind)
    result=dict(scope="Pinned Chromium reference for exact frozen Bootstrap baseline and controlled CSS override variants, plus owned pseudo-element probes. Native comparisons only when explicitly run; no PNG artifacts.",
        chromium_sha256=PIN,bootstrap=[],owned=[],owned_generated_blocks=[],native_sha256=None,native_exact_dashboard=None)
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
            args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        for w in (767,1280):result["bootstrap"].append(bootstrap(browser,routes,w))
        ctx=browser.new_context(offline=True,java_script_enabled=False,color_scheme="light",viewport={"width":450,"height":240})
        page=ctx.new_page()
        if a.native is not None:result["native_sha256"]=sha(a.native.read_bytes())
        for case,(css,body,active) in OWNED.items():
            source="<style>"+OWNED_BASE+css+"</style>"+body
            page.set_content("<!doctype html>"+source+"<style>body{margin:0}</style>")
            chrome=page.evaluate(OWNED_OBSERVE)
            assert chrome["bg"]==RGB and chrome["hit"] and bool(chrome["active"])==active,(case,chrome)
            candidate=None
            if a.native is not None:
                run=subprocess.run([str(a.native),"snapshot","--certify-static","--fixture-block-flow"],input=("<!doctype html>"+source).encode(),capture_output=True,timeout=5)
                candidate=native_result(run)
                geometry=None
                if run.returncode==0 and len(candidate["actions"])==1:
                    rect=candidate["actions"][0]["rect"]
                    geometry=[rect[k] for k in ("x","y","width","height")]
                candidate["compatible_dormant_paint"]=(not active and run.returncode==0 and candidate["own_fill"] and geometry==chrome["rect"])
                candidate["explicit_failure_without_partial_snapshot"]=(run.returncode==1 and not run.stdout)
            result["owned"].append({"case":case,"expected_active":active,"chromium":chrome,"native":candidate})
        cdp=ctx.new_cdp_session(page)
        cdp.send("DOM.enable")
        for name,(css,colors) in BLOCKS.items():
            source="<!doctype html><style>"+OWNED_BASE+css+"</style><section class=host><button id=target>Control</button></section>"
            page.set_content(source+"<style>body{margin:0}</style>")
            chrome=page.evaluate(OWNED_OBSERVE)
            assert set(chrome["active"])==set()  # active boxes belong to the structural owner, not button
            assert chrome["hit"]
            chrome["generated"]={color:pseudo_rect(cdp,".host",k[2:]) for k,color in colors.items()}
            assert all(q is not None for q in chrome["generated"].values()),(name,chrome)
            candidate=None
            if a.native is not None:
                run=subprocess.run([str(a.native),"snapshot","--certify-static","--fixture-block-flow"],
                    input=source.encode(),capture_output=True,timeout=5)
                candidate=native_result(run)
                candidate["expected_geometry_exact"]=False
                if run.returncode==0:
                    expected=chrome["rect"]
                    actual=None
                    if len(candidate["actions"])==1:
                        rect=candidate["actions"][0]["rect"]
                        actual=[rect[k] for k in ("x","y","width","height")]
                    candidate["expected_geometry_exact"]=(actual==expected and
                        all(candidate["rects"].get(color)==[rect] for color,rect in chrome["generated"].items()))
            result["owned_generated_blocks"].append({"case":name,"chromium":chrome,"native":candidate})
        ctx.close()
        browser.close()
    if a.native is not None:result["native_exact_dashboard"]=native_dash(a.native,routes)
    a.output.write_text(json.dumps(result,indent=2)+"\n")
    print("Bootstrap reference",len(result["bootstrap"]),"widths x3 variants;",
          len(result["owned"]),"owned controls;", "native recorded" if a.native else "native not run.")
    if a.native is not None:
        failures=[
            r["case"] for r in result["owned"]
            if not r["native"]["explicit_failure_without_partial_snapshot" if r["expected_active"] else "compatible_dormant_paint"]
        ] + [r["case"] for r in result["owned_generated_blocks"] if not r["native"]["expected_geometry_exact"]]
        assert not failures, failures

if __name__=="__main__":
    main()
