"""Chromium differential for computed font-relative box geometry, not WPT script execution."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

from playwright.sync_api import sync_playwright
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from chromium_gate import chromium_identity
from wide_css import git_blobs

SVG = "{http://www.w3.org/2000/svg}"
COLOR = "#038040"
WIDTHS = (639, 640, 1279, 1280)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def paint(result, color):
    svg = ET.fromstring(result["svg"])
    return [[float(node.attrib[k]) for k in ("x", "y", "width", "height")]
            for node in svg.findall(SVG + "rect") if node.get("fill") == color]

def native(exe, source, width, mode=None, steps=()):
    args = ["snapshot", "--viewport", str(width), "440"] if mode is None else ["snapshot", mode, *steps]
    p = subprocess.run([str(exe), *args], input=source.encode(), capture_output=True, timeout=8)
    if p.returncode:
        if p.stdout:
            raise ValueError("Failed transaction leaked partial output")
        return p.stderr.decode().splitlines()[0].split(": ",1)[-1]
    return json.loads(p.stdout)

def html(styles, layout, shell):
    style = "<style>"+styles+"</style>"
    if shell == "full":
        return "<!doctype html><html><head>"+style+"</head><body>"+layout+"</body></html>"
    if shell == "body":
        return "<!doctype html>"+style+"<body>"+layout+"</body>"
    return "<!doctype html>"+style+layout

def inspect(page):
    return page.evaluate("""() => {
        const e=document.querySelector('#probe'),r=e.getBoundingClientRect();
        const s=getComputedStyle(e);
        return {rect:[r.x,r.y,r.width,r.height], rgb:s.backgroundColor,
            fonts:[document.documentElement,document.body,e].map(n=>getComputedStyle(n).fontSize)};
    }""")

def compare_case(page, new, old, label, css, shell="full", width=700, enrollment=None, expected_error=None, layout='<div id="probe"></div>'):
    src = html(css, layout, shell)
    page.set_viewport_size({"width":width,"height":440})
    page.set_content(src)
    page.add_style_tag(content="body{margin:16px;display:flow-root}")
    chrome = inspect(page)
    channels = list(map(int,re.findall(r"[0-9]+",chrome["rgb"])))
    color = "#"+"".join(f"{value:02x}" for value in channels)
    now, before = (native(exe,src,width) for exe in (new,old))
    actual = paint(now,color) if isinstance(now,dict) else now
    if expected_error is None:
        if actual != [chrome["rect"]]:
            raise ValueError((label,chrome,actual))
    elif actual != expected_error:
        raise ValueError((label,expected_error,actual))
    return {"id":label,"shell":shell,"viewport_width":width,"source_sha256":sha(src.encode()),
            "chromium":chrome,"zig":actual,"baseline":paint(before,color) if isinstance(before,dict) else before,
            "enrollment":enrollment,"expected_unsupported":expected_error}

def upstream_css(wpt_git, source):
    names = ("percentage-rem-low.html","rem-root-font-size-restyle-1.html","rem-unit-root-element.html")
    blobs = git_blobs(wpt_git)  # anchors each extracted byte range to the pinned WPT tree.
    for name in names:
        relative = "css/css-values/"+name
        raw = (source / relative).read_bytes()
        blob = hashlib.sha1(b"blob "+str(len(raw)).encode()+b"\0"+raw).hexdigest()
        if blobs[relative][1] != blob:
            raise ValueError("WPT fixture changed: "+relative)
        style = re.search(rb"<style>(.*?)</style>",raw,re.S)[1].decode()
        enrollment = {"path":relative,"git_blob":blob,"source_sha256":sha(raw),
                      "note":"Only extracted static declarations, not an official WPT pass."}
        if name == names[0]:
            yield name, re.sub(r"/\*.*?\*/","",style,flags=re.S), '<div class="rem" id="probe"></div>', enrollment
        elif name == names[1]:
            yield name, style, '<div id="probe"></div>', enrollment
        else:
            # Only two test assertions project to child paint; root box and line-height
            # are not part of the current compositor profile.
            yield name, ":root{font-size:50px}#probe{width:2rem;height:2rem;background:green}", '<div id="probe"></div>', enrollment

def stable(new, page):
    fixture = """<!doctype html><html><head><style>
    :root{font-size:2rem}
    section{display:block;background:#038040;width:3rem;height:2rem;padding:0}
    section[hidden]{display:none}
    button{display:block;font-size:initial;width:5rem;height:24px;padding:0;background:#225588}
    </style></head><body><section id="panel" hidden></section>
    <button id="show" data-on-click="dom.setHidden('panel',false);">Show</button></body></html>"""
    page.set_viewport_size({"width":440,"height":300})
    page.set_content(fixture)
    page.add_style_tag(content="body{margin:8px}button{appearance:none;border:0}")
    page.evaluate("""() => { const b=document.querySelector("#show"); window.witness=b;
        b.addEventListener("click",()=>document.querySelector("#panel").hidden=false); }""")
    observe = """() => {
        const b=document.querySelector('#show'), p=document.querySelector('#panel');
        const rect=e=>{const r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height]};
        return {button:rect(b),panel:p.hidden?null:rect(p),same:window.witness===b};
    }"""
    chrome = [page.evaluate(observe)]
    page.locator("#show").click()
    chrome.append(page.evaluate(observe))
    first = native(new,fixture,440,"--stable")
    if not isinstance(first,dict):
        raise ValueError(first)
    key = first["actions"][0]["key"]
    second = native(new,fixture,440,"--stable",("--activate",str(first["generation"]),key))
    for snap, cr in zip((first,second),chrome,strict=True):
        action = snap["actions"][0]
        if (list(action["rect"].values()) != cr["button"] or action["key"] != key or not cr["same"]
            or paint(snap,COLOR) != ([] if cr["panel"] is None else [cr["panel"]])
            or paint(snap,"#225588") != [cr["button"]]):
            raise ValueError((action,cr))
    if second["generation"] != first["generation"]+1:
        raise ValueError("No new generation")
    return {"fixture_sha256":sha(fixture.encode()),"chromium":chrome,"stable_key":key,
            "generations":[first["generation"],second["generation"]]}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for field in ("chromium","baseline","candidate","wpt-git","source","output"):
        p.add_argument("--"+field,type=Path,required=True)
    a=p.parse_args()
    exe,version,browser_sha=chromium_identity(a.chromium,"158.0.8127.107")
    base,new=a.baseline.resolve(strict=True),a.candidate.resolve(strict=True)
    cases=[]
    common="#probe{display:block;padding:0;background:"+COLOR+";"
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(exe),chromium_sandbox=True,
            args=["--disable-background-networking","--disable-sync"])
        try:
            context=browser.new_context(offline=True)
            page=context.new_page()
            for shell in ("full","body","fragment"):
                for width in WIDTHS:
                    css="html{font-size:2rem}body{font-size:75%}"+common+"font-size:1.5em;width:2em;height:2rem}@media(width >= 40em){#probe{background:#225588}}"
                    cases.append(compare_case(page,new,base,"three-bases",css,shell,width))
            for base_size in (8,16,20,24,32,40):
                for font_case,font_value,w,h in (
                    ("parent-relative","125%","4em","2rem"),
                    ("initial","initial","2em","1rem"),
                    ("inherit","inherit","2em","1rem"),
                    ("unset","unset","2em","1rem"),
                    ("case-and-number","+1.25e0EM","3e0em","2ReM"),
                    ("variables","var(--font)","var(--box)","2rem"),
                ):
                    css=(f":root{{font-size:{base_size}px}} body{{font-size:1.2em}}"
                        +common+f"--font:1.25em;--box:4em;font-size:{font_value};width:{w};height:{h}}}")
                    # Integral paint scope: parent font can be fractional, but
                    # geometry cases that use inherited 1.2em use 5em.
                    if font_case in ("inherit","unset"):
                        css=css.replace("width:2em","width:5em")
                    if font_case=="case-and-number":
                        css=css.replace("width:3e0em","width:4e0em")
                    cases.append(compare_case(page,new,base,f"{font_case}:{base_size}",css))
            for label,css in (
                ("edges",":root{font-size:2rem}"+common+"width:3rem;height:2rem;font-size:24px;padding:.5em 1rem;margin:.25em -0.5rem .25em -0.25rem}"),
                ("empty-subcell-box",":root{font-size:8px}"+common+"width:.625rem;height:.375rem}"),
                ("bounds",":root{font-size:2rem}"+common+"width:5rem;min-width:2em;max-width:3rem;height:1rem}"),
                ("override",":root{font-size:2rem}"+common+"width:.1em;height:1rem} div#probe{width:2rem!important}"),
                ("fractional-font-integral-box",":root{font-size:16.25px}"+common+"width:4rem;height:4em}"),
                ("inherited-rem-font-size",":root{font-size:20px}body{font-size:.5rem}"+common+"width:2em;height:2rem}"),
                ("invalid-var-inherits",":root{font-size:24px}body{font-size:.5em}"+common+"font-size:var(--missing);width:2em;height:2rem}"),
            ):
                cases.append(compare_case(page,new,base,label,css))
            for label,css,layout,origin in upstream_css(a.wpt_git,a.source):
                cases.append(compare_case(page,new,base,label,css+"#probe{padding:0}","fragment",enrollment=origin,layout=layout))
            for label,decl,error,layout in (
                ("subpixel","width:.1em;height:1rem","UnsupportedFractionalGeometry",'<div id="probe"></div>'),
                ("out-of-profile","width:1e9rem;height:1rem","ComputedLengthLimit",'<div id="probe"></div>'),
                ("authored-text-metrics","width:3rem;height:1rem;font-size:24px","UnsupportedFontMetrics",'<div id="probe">Actual text</div>'),
            ):
                cases.append(compare_case(page,new,base,label,common+decl+"}",expected_error=error,layout=layout))
            stable_report=stable(new,page)
        finally:
            browser.close()
    matched=sum(row["expected_unsupported"] is None for row in cases)
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps({"scope":"Authored and traceable static projections; box paint, not text or full WPT.",
        "reference_profile":"Chromium body margin matches compositor inset and flow-root disables parent/child top-margin collapse.",
        "chromium":{"version":version,"sha256":browser_sha},"before_sha256":sha(base.read_bytes()),
        "after_sha256":sha(new.read_bytes()),"matched":matched,"cases":cases,"stable":stable_report},indent=2)+"\n")
    print(f"{matched} box paints matched Chromium; {len(cases)-matched} scope rejections; 2 stable transaction generations.")

if __name__=="__main__":
    main()
