"""Pinned Chromium reference, including exact frozen Bootstrap control metadata."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
BASE = "https://getbootstrap.com"
DASH = "/docs/5.3/examples/dashboard/"
ROUTES = {
    DASH: ("new-dashboard.html", "text/html", "d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"),
    "/docs/5.3/dist/css/bootstrap.min.css": ("bootstrap.min.css", "text/css", "9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"),
    DASH + "dashboard.css": ("dashboard.css", "text/css", "36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d"),
}
GROUPS = [
    ("light", "light"), ("dark", "dark"), ("either", "light dark"),
    ("reverse", "dark light"), ("normal", "normal"), ("reset", "initial"),
    ("inherit", "inherit"), ("unset", "unset"), ("only", "only light"),
]
# Only the environment sets prefers-color-scheme. Author scheme declarations
# on elements change UA defaults and system colors, not the media preference.
STYLE = """
.case{color:CanvasText;background-color:Canvas}
.field{color:FieldText;background-color:Field}
.author{color:rgb(8,9,10);background-color:rgb(11,12,13)}
@media (prefers-color-scheme: light){.media{color:rgb(21,22,23)}}
@media (prefers-color-scheme: dark){.media{color:rgb(31,32,33)}}
"""
DETAIL = """selector=>{
 const result={};
 function read(e) {
   const s=getComputedStyle(e);
   const out={tag:e.localName,type:e.type||null,color_scheme:s.colorScheme,
     color:s.color,background:s.backgroundColor,border:s.borderTopColor,
     appearance:s.appearance,display:s.display,visibility:s.visibility};
   return out;
 }
 for(const group of document.querySelectorAll(selector)){
   result[group.id] = {group:read(group)};
   for(const e of group.querySelectorAll(":scope > [data-role]"))
       result[group.id][e.getAttribute("data-role")]=read(e);
 }
 return {groups:result, media_dark:matchMedia('(prefers-color-scheme: dark)').matches};
}"""
BOOTSTRAP = """()=>{
 const navbar=document.querySelector("header.navbar");
 return {header_scheme:getComputedStyle(navbar).colorScheme,
  controls:[...navbar.querySelectorAll("button,input")].map(el=>{
   const r=el.getBoundingClientRect(),s=getComputedStyle(el);
   return {tag:el.localName,type:el.type,label:el.getAttribute("aria-label"),
    scheme:s.colorScheme,color:s.color,background:s.backgroundColor,appearance:s.appearance,
    display:s.display,viewport_intersection:r.width>0 && r.height>0 && r.right>0 &&
      r.bottom>0 && r.left<innerWidth && r.top<innerHeight,
    rect:[r.x,r.y,r.width,r.height]};
  })};
}"""

def group_markup(name, scheme, child=""):
    return f"""<section class="case" id="{name}" style="color-scheme:{scheme}">
      <span class="field" data-role="field">Field</span>
      <span class="author" data-role="author">Author</span>
      <span class="media" data-role="media">Media</span>
      <button data-role="button" type="button">Control</button>
      <input data-role="input" type="text" value="Control">
      {child}
    </section>"""

def fixture():
    nested = "".join(group_markup("nested_" + name, scheme) for name,scheme in GROUPS[4:])
    content = "".join(group_markup(name,scheme,nested if name == "dark" else "")
                      for name,scheme in GROUPS[:4])
    return f"<!doctype html><style>{STYLE}</style>{content}"

def check(rows):
    light, dark = (row["groups"] for row in rows)
    assert [r["media_dark"] for r in rows] == [False,True]
    for r,m in ((light,"rgb(21, 22, 23)"),(dark,"rgb(31, 32, 33)")):
        assert r["light"]["group"]["background"] != r["dark"]["group"]["background"]
        assert r["light"]["field"]["background"] != r["dark"]["field"]["background"]
        assert r["light"]["button"]["background"] != r["dark"]["button"]["background"]
        assert r["light"]["input"]["background"] != r["dark"]["input"]["background"]
        for id,group in r.items():
            assert group["media"]["color"]==m, (id,group["media"])
            assert group["author"]["color"]=="rgb(8, 9, 10)"
            assert group["author"]["background"]=="rgb(11, 12, 13)"
        for reset_name in ("nested_normal","nested_reset","nested_only"):
            assert r[reset_name]["group"]["background"]==r["light"]["group"]["background"]
        for inherit_name in ("nested_inherit","nested_unset"):
            assert r[inherit_name]["button"]["background"]==r["dark"]["button"]["background"]
    for name in ("light","dark"):
        assert {k:v for k,v in light[name].items() if k!="media"}=={k:v for k,v in dark[name].items() if k!="media"}
    for name in ("either","reverse"):
        assert light[name]["group"]["background"]==light["light"]["group"]["background"]
        assert dark[name]["group"]["background"]==dark["dark"]["group"]["background"]

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",required=True,type=lambda x:Path(x).resolve())
    p.add_argument("--output",required=True,type=Path)
    p.add_argument("--frozen-dashboard",type=lambda x:Path(x).resolve())
    a=p.parse_args()
    assert sha256(a.chromium.read_bytes()).hexdigest()==PIN
    authored=fixture()
    rows, dashboard = [], []
    routes={}
    if a.frozen_dashboard:
        for path,(name,kind,digest) in ROUTES.items():
            raw=(a.frozen_dashboard/name).read_bytes()
            assert sha256(raw).hexdigest()==digest
            routes[BASE+path]=(raw,kind)
    def route(req):
        found=routes.get(req.request.url)
        if found is None:
            req.abort()
        else:
            req.fulfill(status=200,body=found[0],content_type=found[1]+"; charset=UTF-8")
    with sync_playwright() as pw:
        b=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
            args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        for pref in ("light","dark"):
            ctx=b.new_context(offline=True,java_script_enabled=False,color_scheme=pref,service_workers="block")
            page=ctx.new_page()
            page.set_content(authored)
            rows.append({"preference":pref,**page.evaluate(DETAIL,".case")})
            ctx.close()
            if routes:
                for width in (767,768,1280):
                    ctx=b.new_context(offline=True,java_script_enabled=False,color_scheme=pref,
                        service_workers="block",viewport={"width":width,"height":800})
                    ctx.route("**/*",route)
                    page=ctx.new_page()
                    assert page.goto(BASE+DASH,wait_until="load").ok
                    dossier=page.evaluate(BOOTSTRAP)
                    assert dossier["header_scheme"]=="dark"
                    assert [(r["tag"],r["type"]) for r in dossier["controls"]]==[
                        ("button","button"),("button","button"),("input","text")]
                    dashboard.append(dict(preference=pref,viewport_width=width,**dossier))
                    ctx.close()
        b.close()
    check(rows)
    a.output.parent.mkdir(exist_ok=True,parents=True)
    a.output.write_text(json.dumps(dict(scope="Pinned Chromium reference only; no native result or screenshot.",
        chromium_sha256=PIN,fixture_sha256=sha256(authored.encode()).hexdigest(),authored=rows,
        frozen_dashboard=dashboard),indent=2)+"\n")
    print("Two reference preferences, nine authored groups each, and",len(dashboard),"frozen navbar observations.")

if __name__=="__main__":
    main()
