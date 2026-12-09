"""Compare painted colors, not glyph shape or whole-page pixels, with pinned Chromium."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET
from PIL import Image
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
COMMON = """<style>
button{display:block;width:140px;height:30px;padding:0;border-width:0}
.canvas{background-color:Canvas;color:CanvasText}
.field{background-color:Field;color:FieldText}
.author{background-color:#102232;color:#f0e1d2}
.media{background-color:#c53164;color:#ffe8f2}
@media (prefers-color-scheme:dark){.media{background-color:#155598;color:#e2edf8}}
</style>"""
NAMES = ["default", "canvas", "field", "author", "media", "deferred"]
GROUPS = [("L","light"),("D","dark"),("N","light dark"),("R","dark light"),("U","normal"),("I","initial"),("H","inherit"),("A","unset"),("O","only light")]
VIEW = {"width":640, "height":2700}
S = "{http://www.w3.org/2000/svg}"

def doc(root="", body=""):
    return f'<!doctype html><html{root}><head>{COMMON}</head><body>{body}</body></html>'

def panel(name, scheme, nested=""):
    controls = ""
    for role in NAMES:
        css = ' style="--bg:Field;--fg:FieldText;background-color:var(--bg);color:var(--fg)"' if role=="deferred" else ""
        controls += f'<button class="{role}"{css}>{name}{role[:3]}</button>'
    return f'<section style="color-scheme:{scheme}">{controls}{nested}</section>'

def rgb_computed(value):
    return bytes(map(int,re.findall(r"\d+",value))).hex()

def run_native(exe, html, pref):
    return subprocess.run([str(exe),"snapshot","--certify-static","--preferred-color-scheme",pref,
                       "--viewport",str(VIEW["width"]),str(VIEW["height"])],
                       input=html.encode(),capture_output=True,timeout=15)

def capture_native(exe, html, pref):
    p=run_native(exe,html,pref)
    assert not p.returncode and not p.stderr,(p.returncode,p.stderr.decode())
    j=json.loads(p.stdout)
    assert j["certificate"]["document_sha256"]==sha256(html.encode()).hexdigest()
    assert j["certificate"]["scope"]=="static-css-admission-v1"
    root=ET.fromstring(j["svg"])
    canvas=root.find(S+"rect").attrib["fill"].removeprefix("#")
    paints={}
    glyphs=[n for n in root.iter(S+"use") if n.get("data-kind")=="glyph"]
    for action in j["actions"]:
        b=action["rect"]
        candidates=[n for n in root.findall(S+"rect")
                    if "x" in n.attrib and
                    all(float(n.attrib[k])==b[k] for k in ("x","y","width","height"))]
        assert len(candidates)==1,(action,len(candidates))
        fills=[]
        for n in glyphs:
            x,y=map(float,re.match(r"translate\(([^,]+),([^)]+)\)",n.attrib["transform"]).groups())
            if b["x"]<=x<b["x"]+b["width"] and b["y"]<=y<b["y"]+b["height"]:
                fills.append(n.attrib["fill"].removeprefix("#"))
        assert fills and len(set(fills))==1, (action,fills)
        paints[action["name"]]={"background":candidates[0].attrib["fill"].removeprefix("#"),
                                "foreground":fills[0]}
    return canvas,paints

def chromium(browser,html,pref):
    ctx=browser.new_context(viewport=VIEW,offline=True,service_workers="block",java_script_enabled=False,color_scheme=pref)
    try:
        p=ctx.new_page()
        p.set_content(html)
        rows=p.locator("button").evaluate_all("""els => els.map(e=>{const s=getComputedStyle(e),b=e.getBoundingClientRect();return {
          name:e.textContent,foreground:s.color,background:s.backgroundColor,scheme:s.colorScheme,x:b.right-10,y:b.bottom-8};})""")
        png=Image.open(BytesIO(p.screenshot())).convert("RGB")
        paints={}
        for r in rows:
            background=rgb_computed(r["background"])
            assert bytes(png.getpixel((int(r["x"]),int(r["y"])))).hex()==background,r
            paints[r["name"]]={"background":background,"foreground":rgb_computed(r["foreground"])}
        return bytes(png.getpixel((0,0))).hex(),paints
    finally:
        ctx.close()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("chromium","native","output"): p.add_argument("--"+key,required=True,type=lambda x:Path(x).resolve())
    a=p.parse_args()
    assert sha256(a.chromium.read_bytes()).hexdigest()==PIN
    nested="".join(panel(*x) for x in GROUPS[4:])
    body="".join(panel(*x,nested if x[0]=="D" else "") for x in GROUPS[:4])
    body += '<section style="color-scheme:dark;color:#ff0"><button>UaOverride</button><button style="color:inherit">InheritColor</button></section>'
    rows=[]
    with sync_playwright() as pw:
        b=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
           args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        for pref in ("light","dark"):
            for name,html,canvas in (
                ("scoped",doc(body=body),False),
                ("root-fixed",doc(' style="color-scheme:dark"', '<button>Root</button>'),True),
                ("root-negotiated",doc(' style="color-scheme:light dark"', '<button>Root</button>'),True)):
                c,cp=chromium(b,html,pref)
                n,np=capture_native(a.native,html,pref)
                assert cp==np,(pref,name,{label:(v,np.get(label)) for label,v in cp.items() if v!=np.get(label)})
                if canvas: assert c==n,(pref,name,c,n)
                rows.append({"preference":pref,"name":name,"document_sha256":sha256(html.encode()).hexdigest(),
                    "matched_palette_pairs":cp,"native_canvas":n,"reference_canvas":c,"compared_canvas":canvas})
        b.close()
    controls=[]
    for name,html,reason in (
      ("input-unimplemented",doc(body='<section style="color-scheme:dark"><input value="Text"></section>'),"UnsupportedElement"),
      ("disabled-palette-unimplemented",doc(body='<button style="color-scheme:dark" disabled>Disabled</button>'),"UnsupportedThemedDisabledButton"),
      ("meta-scheme-unimplemented",'<!doctype html><meta name="color-scheme" content="dark"><p>Text</p>',"MetaColorSchemeUnproven"),
      ("media-value-unimplemented",'<!doctype html><style>@media(prefers-color-scheme:no-preference){button{color:red}}</style><button>Text</button>',"UnsupportedMedia")):
        r=run_native(a.native,html,"light")
        assert r.returncode==1 and not r.stdout and reason in r.stderr.decode(),(name,r.returncode,r.stderr)
        controls.append({"name":name,"error":reason,"atomic_refusal":True})
    count=sum(len(r["matched_palette_pairs"]) for r in rows)
    a.output.write_text(json.dumps({
      "scope":"Authored native Burin background/glyph fill vs Chromium computed colors, with Chromium interior pixels also checked; no claim of whole-control pixels, font/geometry or HTML inputs.",
      "chromium_sha256":PIN,"native_sha256":sha256(a.native.read_bytes()).hexdigest(),
      "cases":rows,"matched_paint_pairs":count,"matched_canvases":4,"refusals":controls},indent=2)+"\n")
    print(f"{count} paired background/foreground paints, 4 canvases, {len(controls)} atomic refusals")
if __name__=="__main__": main()
