"""Join the Zig cascade, parsed local font and strut metrics; compare scoped Chromium observations."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FONT_SHAS={
    "regular":"89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
    "bold":"e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
}
CASES=(
    ("unitless-recomputes", "html{font-size:20px}#parent{font-size:16px;line-height:1.5}#child{font-size:30px}","regular"),
    ("percentage-inherits-px", "html{font-size:20px}#parent{font-size:16px;line-height:150%}#child{font-size:30px}","regular"),
    ("relative-parent-font", "html{font-size:20px}#parent{font-size:16px;line-height:2em}#child{font-size:30px}","regular"),
    ("rem-uses-root", "html{font-size:20px}#parent{font-size:16px;line-height:1.25rem}#child{font-size:30px}","regular"),
    ("fractional-author-length", "#parent{font-size:16px;line-height:23.5px}#child{font-size:30px}","regular"),
    ("normal-remains-font-dependent", "#parent{font-size:16px;line-height:normal}#child{font-size:30px}","regular"),
    ("bold-face-actual-advance", "#parent{font-size:16px;line-height:21px}#child{font-size:30px}","bold"),
    ("custom-property-inherits", "#parent{font-size:16px;--leading:1.4;line-height:var(--leading)}#child{font-size:30px;line-height:var(--leading)}","regular"),
)
QUERY="""()=>Object.fromEntries(['parent','child'].map(id=>{
 const host=document.getElementById(id);
 const e=host.firstElementChild, css=getComputedStyle(host);
 const range=new Range();range.selectNodeContents(e);
 const r=range.getBoundingClientRect(), mark=host.querySelector(':scope > i').getBoundingClientRect();
 return [id,{font_px:parseFloat(css.fontSize),line_px:css.lineHeight==='normal'?null:parseFloat(css.lineHeight),
             text_width:r.width,baseline:mark.y-host.getBoundingClientRect().y}];
}))"""
SAMPLE="WWii"
DOC=('<main id="dummy"><div id="parent"><span id="parenttext">WWii</span><i></i>'
     '<div id="child"><span id="childtext">WWii</span><i></i></div></div></main>')

def digest(raw): return sha256(raw).hexdigest()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("chromium","probe","regular","bold","output"):
        p.add_argument("--"+k,type=Path,required=True)
    a=p.parse_args()
    assert digest(a.chromium.read_bytes())==PIN
    paths={k:getattr(a,k).resolve() for k in FONT_SHAS}
    raw={k:v.read_bytes() for k,v in paths.items()}
    assert {k:digest(v) for k,v in raw.items()}==FONT_SHAS
    rows=[]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True)
        for case, css, face in CASES:
            with browser.new_context(offline=True,java_script_enabled=False,viewport={"width":440,"height":240}) as ctx:
                def route(r):
                    if r.request.url=="https://owned.test/font":
                        r.fulfill(status=200,content_type="font/ttf",body=raw[face])
                    elif r.request.url=="https://owned.test/fixture":
                        style=('@font-face{font-family:Locked;src:url(/font) format("truetype")}'
                               'html{font-family:Locked;font-kerning:none;font-variant-ligatures:none}'
                               'i{display:inline-block;height:0;width:0}'+css)
                        r.fulfill(status=200,content_type="text/html",body='<!doctype html><style>'+style+'</style>'+DOC)
                    else:
                        r.abort()
                ctx.route("**/*",route)
                page=ctx.new_page()
                assert page.goto("https://owned.test/fixture",timeout=6000).ok
                page.screenshot(timeout=6000) # Wait for the test-only pinned face.
                chrome=page.evaluate(QUERY)
                cdp=ctx.new_cdp_session(page)
                cdp.send("DOM.enable")
                cdp.send("CSS.enable")
                root=cdp.send("DOM.getDocument")["root"]["nodeId"]
                for node in ("parent","child"):
                    id_=cdp.send("DOM.querySelector",{"nodeId":root,"selector":"#"+node+"text"})["nodeId"]
                    fonts=cdp.send("CSS.getPlatformFontsForNode",{"nodeId":id_})["fonts"]
                    assert len(fonts)==1 and fonts[0]["isCustomFont"] and fonts[0]["glyphCount"]==4, (node, fonts)
                    chrome[node]["postscript"]=fonts[0]["postScriptName"]
            native_run=subprocess.run([str(a.probe.resolve()),str(paths[face]),SAMPLE], input=css.encode(),
                                      capture_output=True,timeout=6,check=True)
            zig=json.loads(native_run.stdout)
            for role in ("parent","child"):
                got,want=zig[role],chrome[role]
                want["width_delta"]=got["unshaped_advance"]-want["text_width"]
                want["baseline_delta"]=got["bounds"]["above"]-want["baseline"]
                want["width_within_subpixel_probe_tolerance"]=abs(want["width_delta"])<=1/32
                assert got["font_px"]==want["font_px"]
                assert got["line_px"]==want["line_px"] or (
                    got["line_px"] is not None and want["line_px"] is not None
                    and abs(got["line_px"]-want["line_px"])<=1e-10), (case,role,got,want)
            rows.append({"case":case,"face":face,"chromium":chrome,"zig":zig})
        browser.close()
    a.output.write_text(json.dumps({"scope":"Computed font and line values paired; unshaped widths and baseline placement measured as independent differences, not renderer parity.",
        "chromium":PIN,"probe":digest(a.probe.read_bytes()),"fonts":FONT_SHAS,"cases":rows},indent=2)+"\n")
    print(f"{len(rows)} paired CSS computation controls; width and baseline deltas recorded independently")
if __name__=="__main__":
    main()
