"""Audit which real pointer states an offline linked Dashboard viewport can share."""
import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path
import time
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright
from replay import ORIGIN, DOC, PINS, CHROME

def sha(data): return hashlib.sha256(data).hexdigest()

p=argparse.ArgumentParser()
for name in ("archive","chromium","report"):
    p.add_argument("--"+name,type=Path,required=True)
a=p.parse_args()
assert sha(a.chromium.read_bytes()) == CHROME
assets={route:(a.archive/entry[0]).read_bytes() for route,entry in PINS.items()}
assert all(sha(data)==PINS[path][2] for path,data in assets.items())
dynamic_probe="""() => {
  const all=[...document.querySelectorAll(':hover')];
  const signature=e=>[e.tagName,e.id,...e.classList].join(' ');
  const geometry=selector=>{
    const r=document.querySelector(selector).getBoundingClientRect();
    return [r.x,r.y,r.width,r.height];
  };
  const sheetSelectors=[];
  const count={hover:0, active:0, focus:0};
  const walk = (rules, active) => {
    for (const r of rules) {
      if (r.selectorText) {
        for (const p of Object.keys(count)) if (r.selectorText.includes(':'+p)) ++count[p];
        if (active && r.selectorText.includes(':hover')) {
          let matched=[]; try { matched=[...document.querySelectorAll(r.selectorText)].map(signature) } catch {}
          if (matched.length) sheetSelectors.push([r.selectorText,matched]);
        }
      }
      if (r.cssRules) walk(r.cssRules, active && (r.constructor.name === 'CSSMediaRule' ? matchMedia(r.conditionText).matches :
         r.constructor.name === 'CSSSupportsRule' ? CSS.supports(r.conditionText) : true));
    }
  };
  for (const sheet of document.styleSheets) walk(sheet.cssRules,true);
  return {scrollY:window.scrollY, scrollHeight:document.scrollingElement.scrollHeight,
    hoverChain:all.map(signature), hoveredRules:sheetSelectors, selectorCounts:count,
    sidebarScroll:document.querySelector('#sidebarMenu .offcanvas-body').scrollTop,
    geometry:{header:geometry('header'), table:geometry('table'), tbody:geometry('tbody'), theme:geometry('button#bd-theme'), icon:geometry('button#bd-theme svg')}}
}"""

def rgb(data):
    with Image.open(BytesIO(data)) as img:
        return img.convert("RGB")

def delta(before,after):
    diff=ImageChops.difference(rgb(before),rgb(after))
    return {"pixels":sum(any(px) for px in diff.get_flattened_data()), "box":diff.getbbox()}

with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True,
        args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    def open_page():
        ctx=browser.new_context(viewport={"width":1280,"height":480},device_scale_factor=1,offline=True,
                                 java_script_enabled=False,service_workers="block",color_scheme="light")
        served=[]
        def fulfill(r):
            path=r.request.url[len(ORIGIN):] if r.request.url.startswith(ORIGIN+"/") else None
            if r.request.method=="GET" and path in assets:
                served.append(path)
                r.fulfill(status=200,body=assets[path],content_type=PINS[path][1],
                          headers={"Content-Security-Policy":"default-src 'none'; style-src 'self' 'unsafe-inline'; img-src data:"})
            else: r.abort()
        ctx.route("**/*",fulfill)
        page=ctx.new_page()
        assert page.goto(ORIGIN+DOC,wait_until="load").ok
        assert sorted(served)==sorted(assets)
        return ctx,page
    def settle(page):
        # Bootstrap buttons may transition in 150ms. Compare settled states.
        time.sleep(.30)
        return page.evaluate(dynamic_probe),page.screenshot()
    row=[]
    references={}
    for y in (0,160,228):
        ctx,page=open_page()
        page.mouse.move(-16,-16)
        page.evaluate("y=>window.scrollTo({top:y,behavior:'instant'})",y)
        observation,pixels=settle(page)
        assert observation["scrollY"]==y and not observation["hoverChain"], observation
        references[y]=(observation,pixels)
        row.append({"test":"outside-pointer programmatic root scroll","observation":observation,"rgb_sha256":sha(rgb(pixels).tobytes())})
        ctx.close()
    for label, point in (("table body",(900,440)),("sidebar link",".sidebar .nav-link:not(.active)"),("toolbar button",".btn-toolbar button"),
                         ("theme","button#bd-theme")):
        for y in (0,160,228):
            ctx,page=open_page()
            page.evaluate("y=>window.scrollTo({top:y,behavior:'instant'})",y)
            if isinstance(point,str):
                box=page.locator(point).first.bounding_box()
                if not box or box["y"]+box["height"]/2 < 0 or box["y"]+box["height"]/2 >= 480:
                    row.append({"test":"hover "+label,"root_scroll":y,"status":"point no longer in view"})
                    ctx.close()
                    continue
                x,yy=box["x"]+box["width"]/2,box["y"]+box["height"]/2
            else: x,yy=point
            page.mouse.move(x,yy)
            observation,pixels=settle(page)
            assert observation["scrollY"]==y
            ref,refpixels=references[y]
            row.append({"test":"hover "+label,"pointer":[x,yy],"observation":observation,
                        "same_geometry":observation["geometry"]==ref["geometry"],"compared_to_outside":delta(refpixels,pixels)})
            ctx.close()
    for label,point in (("table body",(900,440)),("sidebar",(80,385))):
        ctx,page=open_page()
        page.mouse.move(*point)
        page.mouse.wheel(0,160)
        observation,pixels=settle(page)
        y=observation["scrollY"]
        row.append({"test":"one real wheel "+label,"pointer":point,"observation":observation,
                    "compared_to_programmatic_at_same_offset":delta(references[y][1],pixels) if y in references else None})
        ctx.close()
    browser.close()
# Positive controls prevent a static/no-hover implementation from passing.
by_test = {}
for observation in row:
    by_test.setdefault(observation["test"], []).append(observation)
assert [r["observation"]["scrollY"] for r in by_test["outside-pointer programmatic root scroll"]] == [0,160,228]
assert [r["observation"]["geometry"]["table"][1] for r in by_test["outside-pointer programmatic root scroll"]] == [181.78125,21.78125,-46.21875]
assert all(r["observation"]["geometry"]["header"][1] == 0 for r in by_test["outside-pointer programmatic root scroll"])
for key in ("theme", "icon"):
    boxes = [r["observation"]["geometry"][key] for r in by_test["outside-pointer programmatic root scroll"]]
    assert len({tuple(box) for box in boxes}) == 1 and boxes[0][1] > 400, (key, boxes)
assert all(r["compared_to_outside"]["pixels"] == 0 and r["same_geometry"] for r in by_test["hover table body"])
assert [r["compared_to_outside"]["pixels"] for r in by_test["hover theme"]] == [2147,2147,2147]
assert by_test["hover toolbar button"][0]["compared_to_outside"]["pixels"] == 1576
assert by_test["hover sidebar link"][0]["compared_to_outside"]["pixels"] == 302
assert by_test["one real wheel table body"][0]["observation"]["scrollY"] == 160
assert by_test["one real wheel table body"][0]["compared_to_programmatic_at_same_offset"]["pixels"] == 0
assert by_test["one real wheel sidebar"][0]["observation"]["scrollY"] == 160
assert by_test["one real wheel sidebar"][0]["compared_to_programmatic_at_same_offset"]["pixels"] == 473
a.report.write_text(json.dumps({"scope":"Chromium only; immutable linked replay, JavaScript disabled, sandbox on, test-harness evaluation outside page script, no network", "page":ORIGIN+DOC,
    "chromium_sha256":CHROME,"records":row},indent=2)+"\n")
