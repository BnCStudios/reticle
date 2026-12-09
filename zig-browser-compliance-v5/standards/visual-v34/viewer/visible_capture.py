"""Capture actual owned-fixture browser frames and write the offline evidence viewer."""
from __future__ import annotations

import argparse
import base64
from hashlib import sha256
from importlib.util import module_from_spec, spec_from_file_location
from io import BytesIO
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image, ImageDraw, ImageFont
from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
SIZE = (440, 300)
STATIC = b"""<!doctype html><html lang=en><head><meta charset=utf-8><title>Field Notes: volunteer schedule</title><style>
html{background-color:#183730}
body{margin:12px 18px;padding:8px;background-color:#eee8de;color:#153f35}
section{display:block;width:360px;height:42px;padding:8px;background-color:#ffffff;margin:0;color:#153f35}
#band{height:18px;background-color:#184a3e;color:#ffffff}
#panel{height:55px;background-color:#d3eade}
button{display:block;width:150px;height:30px;padding:0;border-width:0;color:#ffffff;background-color:#007654;margin:0}
</style></head><body>
<section id=band>FIELD NOTES / LOCAL PLANNER</section><section><span>Volunteer schedule</span></section><section id=panel><span>Wednesday 12:30 / West desk</span></section><button id=action>Review shift</button>
</body></html>"""
STATIC_URL = "https://owned.test/field-notes"
STATIC_SWATCHES = {"root": ((1,1), (24,55,48)), "body": ((20,14), (238,232,222))}
WORK_STAGES = (
    ("Ready", "The first named action is available."),
    ("Review", "A real pointer activation shows the shift summary."),
    ("Disclosure", "A real keyboard activation reveals the fields; control coordinates are compared against Zig."),
    ("Confirmed", "The run preserves a confirmation number above JavaScript's Number exact-integer range."),
    ("Cancelled", "Undo runs through the actual script and updates the visible action label."),
    ("Review again", "Hide/show preserves the native key and the Chromium object reference."),
    ("Reset", "The final native SVG is byte-identical to the opening frame."),
)


def digest(raw):
    return sha256(raw).hexdigest()


def load_story(path):
    spec = spec_from_file_location("owned_story", path)
    story = module_from_spec(spec)
    spec.loader.exec_module(story)
    return story


def require(ok, message, evidence=None):
    if not ok:
        raise ValueError(f"{message}: {evidence!r}")


def snapshots(browser, story):
    frames, requests, denied = [], [], []
    with browser.new_context(offline=True, service_workers="block", device_scale_factor=1,
                             viewport={"width": SIZE[0], "height": SIZE[1]}) as ctx:
        def route(r):
            path = r.request.url.removeprefix(story.ORIGIN)
            asset = story.ASSETS.get(path) if r.request.url == story.ORIGIN + path else None
            if not asset or r.request.method != "GET":
                denied.append(r.request.url)
                r.abort()
                return
            requests.append(path)
            raw, kind = asset
            r.fulfill(status=200, body=raw, content_type=kind+"; charset=utf-8")
        ctx.route("**/*", route)
        page=ctx.new_page()
        errors=[]
        page.on("pageerror", lambda e: errors.append(str(e)))
        require(page.goto(story.ORIGIN+story.DOC, timeout=8000).ok, "Chromium story not loaded")
        page.add_style_tag(content="body{margin:8px;line-height:16px}")
        page.evaluate(story.INSTALL, story.IDS)
        for index in range(len(story.STEPS)+1):
            observation = page.evaluate(story.OBSERVE, {"ids": story.IDS, "panels":list(story.PANELS)})
            frames.append((observation,page.screenshot(timeout=8000)))
            if index >= len(story.STEPS):
                break
            id = story.STEPS[index]
            action = next(b for b in observation["buttons"] if b["id"] == id)
            require(action["hit"], "Chromium screenshot target invalid", action)
            if index in (1,3):
                page.locator("#"+id).focus()
                page.keyboard.press("Enter")
            else:
                rect=action["rect"]
                page.mouse.click(rect["x"]+rect["width"]/2,rect["y"]+rect["height"]/2)
        require(not errors, "Chromium fixture errors", errors)
    require(requests == [story.DOC, story.STYLE] and not denied, "unexpected Chromium route", (requests,denied))
    return frames


def static_capture(browser, exe):
    result = subprocess.run([str(exe),"snapshot","--certify-static","--standards-body-flow",
                              "--viewport",str(SIZE[0]),str(SIZE[1])],input=STATIC,
                             capture_output=True,timeout=15)
    require(result.returncode == 0 and not result.stderr, "native Field Notes fixture did not render",
            (result.returncode,result.stderr.decode(errors="replace")))
    zig=json.loads(result.stdout)
    with browser.new_context(offline=True, java_script_enabled=False, service_workers="block",
                            device_scale_factor=1,viewport={"width":SIZE[0],"height":SIZE[1]}) as ctx:
        paths=[]
        def route(r):
            if r.request.url == STATIC_URL:
                paths.append(r.request.url)
                r.fulfill(status=200,body=STATIC,content_type="text/html; charset=utf-8")
            else:
                r.abort()
        ctx.route("**/*",route)
        page=ctx.new_page()
        require(page.goto(STATIC_URL,timeout=8000).ok and paths == [STATIC_URL], "static route",paths)
        raw=page.screenshot(timeout=8000)
        chrome=page.evaluate("""() => {
          const rect = ({x,y,width,height}) => ({x,y,width,height});
          const a=document.querySelector('#action'),r=rect(a.getBoundingClientRect());
          return {body:rect(document.body.getBoundingClientRect()), action:r,
                  hit:document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)===a};
        }""")
    require(len(zig["actions"])==1 and zig["actions"][0]["name"]=="Review shift"
            and zig["actions"][0]["rect"]==chrome["action"] and zig["body_geometry"]==chrome["body"]
            and chrome["hit"],"static body/control geometry mismatch",(zig["actions"],chrome))
    return zig, chrome, raw


def verify_swatches(chrome_png, native_png):
    rows = {}
    with Image.open(BytesIO(chrome_png)) as c, Image.open(BytesIO(native_png)) as n:
        chrome, native = c.convert("RGB"), n.convert("RGB")
        for name,(point,expected) in STATIC_SWATCHES.items():
            c_rgb,n_rgb = chrome.getpixel(point),native.getpixel(point)
            require(c_rgb==expected and n_rgb==expected,"Field Notes split-paint sample differs",
                    (name,point,expected,c_rgb,n_rgb))
            rows[name] = {"point":point,"chromium_rgb":c_rgb,"native_rgb":n_rgb}
    return rows


def as_url(raw, suffix):
    return f"data:image/{suffix};base64,"+base64.b64encode(raw).decode()


def rasterize(tool, tmp, svg):
    src,dst = tmp/"native.svg",tmp/"native.png"
    src.write_text(svg,encoding="utf-8")
    dst.unlink(missing_ok=True)
    subprocess.run([str(tool),str(src),"--export-filename="+str(dst)],capture_output=True,check=True,timeout=10)
    return dst.read_bytes()


def paint_data(native, chrome_png, zig_png):
    for raw in (chrome_png,zig_png):
        with Image.open(BytesIO(raw)) as img:
            require(img.size==SIZE,"unexpected pixel dimensions",img.size)
    return {"chromium_png":as_url(chrome_png,"png"),"native_png":as_url(zig_png,"png"),
            "native_svg":as_url(native["svg"].encode(),"svg+xml"),
            "native_svg_sha256":digest(native["svg"].encode()),
            "chromium_png_sha256":digest(chrome_png),"native_png_sha256":digest(zig_png),
            "actions":native["actions"]}


def font(size, face="Regular"):
    return ImageFont.truetype("/usr/share/fonts/truetype/lato/Lato-"+face+".ttf",size)


def contact_sheet(pairs, out):
    # Compositor only labels/positions native pixels; never redraws their contents.
    w,h = 1152,1776
    im=Image.new("RGB",(w,h),"#eff0ea")
    draw=ImageDraw.Draw(im)
    draw.rounded_rectangle((30,28,w-30,190),26,fill="#112a27")
    draw.text((60,47),"BNC   /   ZIG BROWSER LAB   ·   CAPTURE BOOK",font=font(16,"Bold"),fill="#93dcb3")
    draw.text((57,75),"Same task, two engines.",font=font(53,"Black"),fill="#fffef8")
    draw.text((60,144),"Actual 440 × 300 captures · identical owned fixtures · not full pixel parity",font=font(21),fill="#c6ded1")
    for idx,(title,scope,chromium,native) in enumerate(pairs):
        top=211+idx*384
        draw.text((38,top),f"{idx+1:02d}   {title}",font=font(23,"Black"),fill="#112a27")
        draw.text((38,top+33),scope,font=font(16),fill="#3b5751")
        for x,label,raw in ((38,"CHROMIUM  /  headless screenshot",chromium),
                            (636,"ZIG  /  native Burin SVG, rasterized",native)):
            draw.rounded_rectangle((x,top+59,x+478,top+371),radius=14,fill="#fffef8",outline="#cfd9d0",width=1)
            draw.text((x+11,top+67),label,font=font(12,"Bold"),fill="#38564d")
            with Image.open(BytesIO(raw)) as pic:
                # 92% of original pixels fits the labelled proof sheet. Viewer is full 1×.
                img=pic.convert("RGBA").resize((410,280),Image.Resampling.LANCZOS)
                im.paste(img,(x+11,top+85),img)
    draw.text((38,h-24),"Scope: control labels and rectangles on the flow; body/control geometry on Field Notes. Fonts and paint can differ.",
              font=font(14),fill="#395650")
    im.save(out,optimize=True)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("native","chromium","rasterizer","story","output"):
        p.add_argument("--"+key,type=Path,required=True)
    a=p.parse_args()
    native=a.native.resolve(strict=True)
    chromium=a.chromium.resolve(strict=True)
    rasterizer=a.rasterizer.resolve(strict=True)
    out=a.output.resolve()
    require(out.is_dir(),"output directory must exist",out)
    story=load_story(a.story)
    require(digest(chromium.read_bytes())==story.PIN,"wrong Chromium executable pin")
    z,steps=story.real_native(native)
    with TemporaryDirectory(prefix="visible-") as tmp, sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(chromium),chromium_sandbox=True)
        require(browser.version==story.VERSION,"wrong running Chromium",browser.version)
        chrome=snapshots(browser,story)
        static,static_oracle,static_png=static_capture(browser,native)
        browser.close()
        notes=story.compare([c for c,_ in chrome],z)
        raw_pairs=[]
        frames=[]
        for i,((c,c_png), n) in enumerate(zip(chrome,z,strict=True)):
            n_png=rasterize(rasterizer,Path(tmp),n["svg"])
            title,summary=WORK_STAGES[i]
            raw_pairs.append((title, summary, c_png, n_png))
            frames.append({"title":title,"summary":summary,"revision":i+1,
                           "panels":c["panels"],"input":c["inputs"][-1] if c["inputs"] else None,
                           **paint_data(n,c_png,n_png)})
        s_png=rasterize(rasterizer,Path(tmp),static["svg"])
        swatches=verify_swatches(static_png,s_png)
        raw_pairs.append(("Field Notes","Exact body and control boxes, plus sampled root and body colors. Fonts can differ.",static_png,s_png))
        frames.append({"title":"Field Notes","summary":"The dark root frame and light body paint both match at sampled pixels. The body and action boxes match.",
                       "body":static_oracle["body"],"split_paint_samples":swatches,"source_sha256":digest(STATIC),**paint_data(static,static_png,s_png)})
    contact_sheet([raw_pairs[i] for i in (1,2,3,7)],out/"visible-contact-sheet.png")
    data={"size":SIZE,"native_sha256":digest(native.read_bytes()),"chromium_sha256":story.PIN,
          "chromium_version":story.VERSION,"frames":frames}
    safe_json=json.dumps(data,separators=(",",":")).replace("<","\\u003c")
    html=(HERE/"visible_template.html").read_text(encoding="utf-8")
    require(html.count("@@EVIDENCE@@")==1,"viewer template placeholder")
    (out/"visible-replay.html").write_text(html.replace("@@EVIDENCE@@",safe_json),encoding="utf-8")
    evidence={**{k:v for k,v in data.items() if k!="frames"},"scope":"Actual captures. Geometry and milestone-scoped comparisons only; no full screenshot parity.",
              "input_sha256":{**{path:digest(raw) for path,(raw,_) in story.ASSETS.items()},"field-notes":digest(STATIC)},
              "rasterizer":subprocess.run([str(rasterizer),"--version"],capture_output=True,check=True,text=True,timeout=5).stdout.strip(),
              "source_story_sha256":digest(a.story.read_bytes()),"revisions":[{k:v for k,v in f.items()
                if k not in ("native_png","native_svg","chromium_png")} for f in frames],
              "native_action_sequence":steps,"integrated_compared_revisions":len(notes)}
    (out/"visible-evidence.json").write_text(json.dumps(evidence,indent=2,sort_keys=True)+"\n",encoding="utf-8")
    print("Captured 7 matched story revisions + 1 original-input native body-flow page; rendered contact sheet and self-contained offline inspection viewer.")


if __name__=="__main__":
    main()
