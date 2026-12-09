"""Owned static-certificate probes against the pinned Chromium and exact Bootstrap root."""
from __future__ import annotations

import argparse
from dataclasses import dataclass
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET

from PIL import Image
from playwright.sync_api import sync_playwright

CHROMIUM_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
BOOTSTRAP_SHA = "9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"
START = 194
BUTTON = "button{width:120px;height:40px;padding:0;border-width:0;"
BLUE = "#0d6efd"
CONTROL = "<button>Probe</button>"
# Sample an interior pixel away from the label and control edge.
PIXEL_OFFSET = (9, 8)

def sha(raw: bytes) -> str:
    return sha256(raw).hexdigest()

def rgb(hex_color: str) -> tuple[int, int, int]:
    v = bytes.fromhex(hex_color.removeprefix("#"))
    return tuple(v)

@dataclass(frozen=True)
class Probe:
    name: str
    css: str
    body: str = CONTROL
    expected_frame: bool = True
    color: str = BLUE
    filtered: bool = False
    quirks: bool = False
    opt_in: bool = True
    native_error: str | None = None

    def fixture(self) -> bytes:
        doc = "" if self.quirks else "<!doctype html>"
        return (doc + "<style>" + self.css + "</style>" + self.body).encode()

def fixtures(root: str) -> list[Probe]:
    button = BUTTON+"background:var(--bs-blue)}"
    absent = ".carousel{filter:invert(1)}"
    visible = '<div class="sidebar">'+CONTROL+'</div>'
    return [
        Probe("exact-bootstrap-root", root+button),
        Probe("exact-bootstrap-root-requires-opt-in", root+button, expected_frame=False,
              opt_in=False, native_error="DeclarationLimit"),
        Probe("absent-carousel", root+absent+button),
        Probe("present-sidebar", root+".sidebar{filter:invert(1)}"+button, visible,
              expected_frame=False, filtered=True),
        Probe("present-carousel-multiple-class-tokens", root+absent+button,
              '<div class="extra carousel active">'+CONTROL+'</div>', expected_frame=False, filtered=True),
        Probe("present-carousel-entity-encoded", root+absent+button,
              '<div class="carou&#x73;el">'+CONTROL+'</div>', expected_frame=False, filtered=True),
        Probe("ambiguous-selector", root+":is(.sidebar,.carousel)>button{filter:invert(1)}"+button, visible,
              expected_frame=False, filtered=True),
        Probe("conservative-ambiguous-selector-unmatched", root+":is(.unseen,.spare)>button{filter:invert(1)}"+button,
              expected_frame=False),
        Probe("class-case-no-quirks", root+absent+button,
              '<div class="CAROUSEL">'+CONTROL+'</div>'),
        Probe("class-case-quirks", root+absent+button,
              '<div class="CAROUSEL">'+CONTROL+'</div>', expected_frame=False, filtered=True, quirks=True),
        Probe("transitive-inherited-and-inline-refs",
              root+"main{--first:var(--second);--second:var(--bs-blue)}"+BUTTON+"background:red}",
              '<main><button style="background:var(--first)">Probe</button></main>'),
        Probe("transitive-fallback",
              root+"main{--first:var(--unknown,var(--second));--second:var(--bs-blue)}"+
              BUTTON+"background:var(--first)}", '<main>'+CONTROL+'</main>'),
    ]

def chromium_check(chrome, p: Probe) -> dict:
    ctx = chrome.new_context(viewport={"width":640,"height":240}, java_script_enabled=False,
                             service_workers="block",offline=True)
    try:
        page = ctx.new_page()
        page.set_content(p.fixture().decode(), wait_until="load")
        result = page.evaluate("""() => {
          const b=document.querySelector('button'),r=b.getBoundingClientRect(),cs=getComputedStyle(b);
          const filters=[]; for(let n=b;n;n=n.parentElement) {
            const filter=getComputedStyle(n).filter;
            if (filter !== 'none') filters.push(filter);
          }
          const sheet=document.styleSheets[0];
          return {rect:[r.x,r.y,r.width,r.height],color:cs.backgroundColor,filters,
                  compat:document.compatMode,root_declarations: sheet.cssRules[0].style.length,
                  inherited_blue:cs.getPropertyValue('--bs-blue').trim()};
        }""")
        png = Image.open(BytesIO(page.screenshot(timeout=5000))).convert("RGB")
    finally:
        ctx.close()
    x,y,w,h = result["rect"]
    assert (w,h)==(120,40), (p.name,result)
    assert result["color"]=="rgb("+", ".join(map(str,rgb(p.color)))+")",(p.name,result)
    assert result["root_declarations"]==117 and result["inherited_blue"]==BLUE,(p.name,result)
    assert result["filters"]==(["invert(1)"] if p.filtered else []), (p.name,result)
    assert result["compat"]==("BackCompat" if p.quirks else "CSS1Compat"), (p.name,result)
    pixel = png.getpixel((round(x)+PIXEL_OFFSET[0], round(y)+PIXEL_OFFSET[1]))
    expected_pixel = tuple(255-c for c in rgb(p.color)) if p.filtered else rgb(p.color)
    assert pixel==expected_pixel, (p.name,pixel,expected_pixel)
    return {**result,"interior_pixel":pixel}

def native_check(exe: Path, p: Probe, *, baseline: bool) -> dict:
    cmd = [str(exe),"snapshot","--viewport","640","240"]
    if p.opt_in and not baseline:
        cmd.append("--certify-static")
    proc = subprocess.run(cmd,input=p.fixture(),capture_output=True,timeout=10)
    if proc.returncode:
        error = proc.stderr.decode().strip()
        assert not proc.stdout and proc.returncode == 1, (p.name,proc.returncode,error)
        if not baseline:
            assert not p.expected_frame, (p.name,error)
            if p.native_error is not None:
                assert p.native_error in error, (p.name,error)
            if p.opt_in:
                assert "CSS admission" in error, (p.name,error)
        return {"exit":proc.returncode,"error":error,"emitted_frame":False}
    assert not proc.stderr, (p.name,proc.stderr)
    if not baseline:
        assert p.expected_frame, (p.name,"published uncertifiable output")
    response = json.loads(proc.stdout)
    root = ET.fromstring(response["svg"])
    controls = [n for n in root.iter()
                if n.tag.endswith("}rect") and n.get("fill","").lower()==p.color]
    assert len(controls)==1 and len(response["actions"])==1, (p.name,response["actions"],len(controls))
    dims = tuple(float(controls[0].get(k)) for k in ("width","height"))
    action = response["actions"][0]["rect"]
    assert dims==(120,40) and dims==(action["width"],action["height"]), (p.name,dims,action)
    certificate = response.get("certificate")
    if p.opt_in and not baseline:
        assert certificate and certificate["scope"]=="static-css-admission-v1",(p.name,certificate)
        assert certificate["source_sha256"]==sha(p.css.encode()), (p.name,certificate)
        assert certificate["rules_examined"]==certificate["rules_proven_absent"]+certificate["rules_admitted"], (p.name,certificate)
        assert certificate["custom_declarations_examined"]==117, (p.name,certificate)
        assert 0<certificate["custom_declarations_retained"]<117, (p.name,certificate)
        proven_absent = int(p.name in ("absent-carousel", "class-case-no-quirks"))
        assert certificate["rules_proven_absent"]==proven_absent, (p.name,certificate)
        assert len(certificate["absent_rule_numbers"])==len(certificate["absent_rule_offsets"])==proven_absent, (p.name,certificate)
    return {"exit":0,"emitted_frame":True,"color":p.color,"dimensions":dims,"certificate":certificate}

def main() -> None:
    p = argparse.ArgumentParser(description=__doc__)
    for k in ("chromium","source","native","output"):
        p.add_argument("--"+k,type=lambda v:Path(v).resolve(),required=True)
    p.add_argument("--baseline",action="store_true",help="Observe the old engine without certificate assertions.")
    a = p.parse_args()
    source = a.source.read_bytes()
    if sha(source)!=BOOTSTRAP_SHA or sha(a.chromium.read_bytes())!=CHROMIUM_SHA:
        raise ValueError("Pinned input changed")
    rule = re.search(rb":root,\[data-bs-theme=light\]\{[^{}]+\}",source)
    assert rule and rule.start()==START
    rows=[]
    with sync_playwright() as pw:
        chrome=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
           args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        try:
            for item in fixtures(rule[0].decode()):
                c=chromium_check(chrome,item)
                n=native_check(a.native,item,baseline=a.baseline)
                rows.append({"id":item.name,"opt_in":item.opt_in and not a.baseline,
                    "expected_native_frame":item.expected_frame,"html_sha256":sha(item.fixture()),
                    "chromium":c,"native":n})
        finally:
            chrome.close()
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps({"scope":"Exact first Bootstrap qualified rule plus owned controls. Chromium pixel witnesses and native SVG paint, not an original Dashboard render.",
        "bootstrap_sha256":BOOTSTRAP_SHA,"root_offset":START,"root_rule_sha256":sha(rule[0]),
        "chromium_sha256":CHROMIUM_SHA,"native_sha256":sha(a.native.read_bytes()),"baseline":a.baseline,"rows":rows},indent=2)+"\n")
    print(f"{len(rows)} controls: {sum(r['native']['emitted_frame'] for r in rows)} native paints; "
          f"{sum(not r['native']['emitted_frame'] for r in rows)} refused.")

if __name__ == "__main__":
    main()
