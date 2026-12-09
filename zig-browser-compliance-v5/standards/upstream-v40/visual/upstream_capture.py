"""Fresh paired captures of exact pinned script-free WPT test/reference bytes."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import sys
from xml.etree import ElementTree as ET

from PIL import Image,ImageDraw,ImageFont
from playwright.sync_api import sync_playwright

ROOT=next(parent for parent in Path(__file__).resolve().parents if (parent/"zig-browser-compliance-v5"/"standards"/"wide_css.py").is_file())
sys.path.insert(0,str(ROOT/"zig-browser-compliance-v5"/"standards"))
from wide_css import CSP,HEIGHT,WIDTH,REVISION,NS,git_blobs,pair_status,safety,serve,verified_bytes

CHROME_PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
CHROME_VERSION="158.0.8127.107"
FLEX=(
 "css/css-flexbox/flexbox_margin.html",
 "css/css-flexbox/flex-container-margin.html",
 "css/css-flexbox/empty-flex-box-and-margin-collapsing.html",
 "css/css-flexbox/auto-height-with-flex.html",
 "css/css-flexbox/flexbox_inline.html",
 "css/css-flexbox/flexbox_justifycontent-stretch.html",
)
PROFILE=("--certify-static","--standards-body-flow")
SAFE_SVG={"svg","rect","defs","g","clipPath","path","use","linearGradient","radialGradient","stop","line","text","filter","feGaussianBlur","mask","pattern","polygon"}


def hash_(data):
    return sha256(data).hexdigest()


def require(ok,description,detail=None):
    if not ok:
        raise ValueError(f"{description}: {detail!r}")


def pixels(raw):
    with Image.open(BytesIO(raw)) as image:
        require(image.size==(WIDTH,HEIGHT),"frame size changed",image.size)
        image=image.convert("RGB")
        return image.tobytes(),image.getextrema()


def svg_check(source):
    require(len(source)<=4_000_000 and not re.search(r"<!|url\(\s*[\"']?[^#]",source,re.I),"unsafe SVG reference")
    root=ET.fromstring(source)
    require(root.tag==NS+"svg" and root.attrib.get("viewBox")==f"0 0 {WIDTH} {HEIGHT}","bad viewbox",root.attrib)
    for e in root.iter():
        require(e.tag.startswith(NS) and e.tag[len(NS):] in SAFE_SVG,"unexpected SVG tag",e.tag)
        for raw,value in e.attrib.items():
            key=raw.rsplit("}",1)[-1].lower()
            require(not key.startswith("on") and key not in {"base","style"} and (key!="href" or value.startswith("#")),
                    "unexpected SVG attribute",raw)


def capture_native(exe,raw,out,stem,raster):
    cmd=[str(exe.resolve()),"snapshot","--viewport",str(WIDTH),str(HEIGHT),*PROFILE]
    run=subprocess.run(cmd,input=raw,capture_output=True,timeout=15)
    replay=subprocess.run(cmd,input=raw,capture_output=True,timeout=15)
    require((run.returncode,run.stdout,run.stderr)==(replay.returncode,replay.stdout,replay.stderr),"native differed on repeated input")
    stage={"exit":run.returncode,"stdout_bytes":len(run.stdout),"stderr":run.stderr.decode().splitlines()}
    if run.returncode:
        require(run.returncode==1 and not run.stdout,"non-atomic native error",stage)
        return stage,None
    require(not run.stderr,"successful native output contains diagnostic",stage)
    frame=json.loads(run.stdout)
    cert=frame["certificate"]
    require(cert["document_sha256"]==hash_(raw),"document receipt mismatch",cert)
    stage["receipt"]=cert
    picture=frame["svg"]
    svg_check(picture)
    svg=out/f"{stem}-native.svg";png=out/f"{stem}-native.png"
    svg.write_text(picture)
    subprocess.run([raster,str(svg),"--export-area-page",f"--export-width={WIDTH}",f"--export-height={HEIGHT}",
                    f"--export-filename={png}"],check=True,capture_output=True,timeout=20)
    image=png.read_bytes()
    stage["rgb_sha256"]=hash_(pixels(image)[0])
    return stage,image


def capture_chrome(browser,port,path,png_dest,report_geom):
    with browser.new_context(java_script_enabled=False,service_workers="block",device_scale_factor=1,
                             viewport={"width":WIDTH,"height":HEIGHT}) as ctx:
        origin=f"http://127.0.0.1:{port}"
        hits,denied=[],[]
        def route(r):
            if r.request.url==origin+"/"+path and r.request.method=="GET":
                hits.append(r.request.url.removeprefix(origin));r.continue_()
            else:
                denied.append(r.request.url);r.abort()
        ctx.route("**/*",route)
        page=ctx.new_page()
        response=page.goto(origin+"/"+path,timeout=9000,wait_until="load")
        require(response and response.ok,"upstream loopback capture failed",path)
        require(response.headers.get("content-security-policy")==CSP,"fixture safety header missing",path)
        raw=page.screenshot(timeout=9000)
        require(hits==["/"+path] and not denied,"unexpected request",(hits,denied))
        if report_geom:
            # Playwright's installed browser context evaluates observations even
            # though document-provided scripts are disabled and forbidden by CSP.
            locator=page.locator("div").first
            box=locator.bounding_box()
        else:
            box=None
    png_dest.write_bytes(raw)
    return raw,box


def contact(out,report,preferred,filename="wpt-flex-exact.png"):
    frame_w,frame_h=392,294
    sheet=Image.new("RGB",(4*frame_w+72,454),"#142821")
    d=ImageDraw.Draw(sheet)
    def msg(x,y,s,size,c="#f6efe1"):
        f=ImageFont.truetype("/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",size)
        d.text((x,y),s,fill=c,font=f)
    row=report["cases"][preferred]
    native=row["native_pair"]["status"] if "native_pair" in row else "not run"
    msg(18,13,"EXACT UPSTREAM CSS FLEXBOX REFTEST",28)
    msg(18,50,f"{Path(preferred).name}  •  unchanged WPT test and reference  •  native relation: {native}",16,"#c3d8c9")
    for i,(side,engine) in enumerate((("test","chromium"),("reference","chromium"),("test","native"),("reference","native"))):
        x=18+i*(frame_w+12)
        msg(x,80,f"{engine.upper()} / {side.upper()}",13)
        name=out/f"{Path(preferred).stem}-{side}-{engine}.png"
        state=row[side].get("native",{})
        if engine=="native" and state.get("exit")!=0:
            msg(x,130,state.get("stderr",["No native capture"])[-1],14,"#e9c0aa")
        else:
            with Image.open(name) as image:
                image=image.convert("RGB"); image.thumbnail((frame_w,frame_h),Image.Resampling.LANCZOS)
                sheet.paste(image,(x,100))
    if native=="pass" and all(row[side].get("cross_engine",{}).get("different_pixels")==0 for side in ("test","reference")):
        geom=row["test"]["chromium_first_div"]
        if geom:
            msg(18,414,f"Each unchanged 800×600 raster matches across engines (480,000 pixels). Black rectangle: "
                       f"x {geom['x']:g}, y {geom['y']:g}, {geom['width']:g}×{geom['height']:g} px.",17,"#c3d8c9")
    elif native=="pass":
        msg(18,414,"Both engines match their own unchanged WPT references. The engines do not necessarily rasterize text alike.",
            17,"#c3d8c9")
    elif row["test"].get("cross_engine",{}).get("different_pixels")==0 and native!="pass":
        msg(18,414,"The native test side matches Chromium exactly. The native reference refused, so this is not a WPT pass.",
            17,"#c3d8c9")
    sheet.save(out/filename)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--native",type=Path)
    p.add_argument("--prior",type=Path)
    p.add_argument("--roster",type=Path,default=ROOT/"wide-conformance-v39/flex-wpt.json")
    p.add_argument("--git-tree",type=Path,default=ROOT/"chromium-reference-local/wpt-official-v7/source")
    p.add_argument("--source",type=Path,default=ROOT/"wpt-css-corpus-v12"/("wpt-"+REVISION))
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--rasterizer",default="inkscape")
    p.add_argument("--case",action="append")
    a=p.parse_args()
    require(hash_(a.chromium.read_bytes())==CHROME_PIN,"Chromium binary pin changed")
    raw_roster=a.roster.read_bytes()
    catalog=json.loads(raw_roster)
    require(catalog["wpt_revision"]==REVISION and len(catalog["results"])==608,"not sealed v39 flex replay")
    rows={r["test"]:r for r in catalog["results"] if r["cohort"]=="canonical_flexbox"}
    require(len(rows)==406,"wrong canonical flex roster")
    a.output.mkdir(parents=True,exist_ok=True)
    blobs=git_blobs(a.git_tree)
    license_bytes=subprocess.check_output(["git","-C",str(a.git_tree),"show",f"{REVISION}:LICENSE.md"],timeout=10)
    (a.output/"WPT-LICENSE.md").write_bytes(license_bytes)
    roster=a.case or FLEX
    found={}
    for test in roster:
        row=rows[test]
        for side in ("test","reference"):
            path=row[side]; meta=blobs[path]
            require(meta[1]==row[side+"_blob"],"WPT Git blob pin changed",path)
            found[path]=verified_bytes(a.source/path,meta)
            require(not safety(found[path]),"unsafe WPT source",path)
    report={"scope":"Exact WPT reftest bytes, positive target and explicit nearby controls; not a suite score",
            "wpt_revision":REVISION,"selection":list(roster),"parent_roster_sha256":hash_(raw_roster),
            "chromium_sha256":CHROME_PIN,"native_sha256":hash_(a.native.read_bytes()) if a.native else None,
            "prior_sha256":hash_(a.prior.read_bytes()) if a.prior else None,"cases":{}}
    live,worker,bodies=serve()
    try:
        bodies.update({"/"+path:raw for path,raw in found.items()})
        with sync_playwright() as pw,pw.chromium.launch(executable_path=str(a.chromium.resolve()),
                   chromium_sandbox=True,args=["--disable-background-networking","--no-proxy-server"]) as browser:
            require(browser.version==CHROME_VERSION,"wrong Chromium version",browser.version)
            for test in roster:
                row=rows[test]
                one={"operator":row["operator"],"prior_sealed":row["standards_body"],"archived_chromium":row["chromium"]}
                chromium_images=[];native_images=[]
                for side in ("test","reference"):
                    path=row[side];raw=found[path]
                    stem=f"{Path(test).stem}-{side}"
                    c,geometry=capture_chrome(browser,live.server_port,path,a.output/f"{stem}-chromium.png",
                                              test==FLEX[0])
                    (a.output/f"{stem}.html").write_bytes(raw)
                    one[side]={"upstream_path":path,"git_blob":row[side+"_blob"],"sha256":hash_(raw),
                               "chromium_first_div":geometry,"chromium_rgb_sha256":hash_(pixels(c)[0])}
                    chromium_images.append(c)
                    if a.native:
                        state,n=capture_native(a.native,raw,a.output,stem,a.rasterizer)
                        one[side]["native"]=state
                        native_images.append(n)
                        if n:
                            one[side]["cross_engine"]=pair_status(pixels(c),pixels(n),"==")
                    if a.prior:
                        state,_=capture_native(a.prior,raw,a.output,stem+"-prior",a.rasterizer)
                        one[side]["prior_actual"]=state
                one["chromium_pair"]=pair_status(*[pixels(x) for x in chromium_images],row["operator"])
                require(one["chromium_pair"]["status"]==row["chromium"]["status"],"fresh Chromium disagrees with archived status",test)
                if a.native:
                    one["native_pair"]=(pair_status(*[pixels(x) for x in native_images],row["operator"])
                                         if all(native_images) else {"status":"unsupported"})
                report["cases"][test]=one
    finally:
        live.shutdown(); worker.join(); live.server_close()
    contact(a.output,report,roster[0])
    if FLEX[1] in report["cases"] and roster[0]!=FLEX[1]:
        contact(a.output,report,FLEX[1],"wpt-item-margin.png")
    if FLEX[-1] in report["cases"] and roster[0]!=FLEX[-1]:
        contact(a.output,report,FLEX[-1],"wpt-justify-stretch.png")
    (a.output/"wpt-exact.json").write_text(json.dumps(report,indent=2)+"\n")

if __name__=="__main__":
    main()
