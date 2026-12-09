"""Compare compact CSS variable capacity in the native snapshot with pinned Chromium."""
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
ROOT_OFFSET = 194
WIDTH, HEIGHT = 960, 2500
BUTTON_CSS = "button{display:block;width:120px;height:30px;padding:0;border-width:0}"
BLUE = "#0d6efd"

def sha(data: bytes) -> str:
    return sha256(data).hexdigest()

def expand_hex(value: str) -> str:
    if len(value) == 4:
        return "#" + "".join(pair * 2 for pair in value[1:])
    assert re.fullmatch(r"#[\da-f]{6}", value)
    return value

def rgb(color: str) -> tuple[int, int, int]:
    return tuple(bytes.fromhex(expand_hex(color)[1:]))

@dataclass(frozen=True)
class Button:
    label: str
    inline: str
    color: str
    width: int = 120

    def element(self) -> str:
        return f'<button style="{self.inline}">{self.label}</button>'

@dataclass(frozen=True)
class Probe:
    name: str
    css: str
    buttons: tuple[Button, ...]
    abstract_prefix: str = ""
    abstract_suffix: str = ""
    expects_frame: bool = True
    filter_applied: bool = False
    roster: tuple[str, ...] = ()
    min_retained: int | None = None
    absence_count: int | None = None

    def fixture(self) -> bytes:
        return ("<!doctype html><style>" + self.css + "</style>" + self.abstract_prefix
                + "".join(x.element() for x in self.buttons) + self.abstract_suffix).encode()

def make_probes(root: str, variables: list[tuple[str,str]]) -> list[Probe]:
    names = tuple(k for k,_ in variables)
    values = dict(variables)
    painted_colors = [(k,v) for k,v in variables if re.fullmatch(r"#[\da-f]{3}(?:[\da-f]{3})?",v)][:40]
    painted_colors.append(("--bs-form-invalid-border-color", values["--bs-form-invalid-border-color"]))
    actual_paints = tuple(Button("C"+str(i),
                           f"background:var({k})"+(";width:var(--bs-border-radius-2xl)" if i==40 else ""),
                           expand_hex(v),32 if i==40 else 120)
                           for i,(k,v) in enumerate(painted_colors))
    assert len(actual_paints)==41 and len(names)==117
    actual_refs = "".join('<span data-var="'+name+'" style="--captured:var('+name+')"></span>' for name in names)
    roster = Probe("bootstrap-root-all-117-referenced", root+BUTTON_CSS, actual_paints,
                   abstract_suffix=actual_refs, roster=names, min_retained=117)
    locals_css = "main{--basis:33px;"+";".join(f"--slot{i}:var(--basis)" for i in range(36))+"}"
    locals_probe = Probe("local-36-inherited-before-descendant-override", locals_css+BUTTON_CSS,
        tuple(Button("L"+str(i), f"--basis:90px;width:var(--slot{i},12px);background:#1355a1", "#1355a1",33) for i in range(36)),
        "<main>","</main>", min_retained=37)
    theme = '[data-bs-theme=dark]{filter:invert(1)}'
    blue_button = (Button("Theme","background:var(--bs-blue)",BLUE),)
    return [
        roster,
        locals_probe,
        Probe("dark-theme-absent",root+theme+BUTTON_CSS,blue_button,
              '<main data-bs-theme="light">','</main>',absence_count=1),
        Probe("dark-theme-present",root+theme+BUTTON_CSS,blue_button,
              '<main data-bs-theme="dark">','</main>',False,True),
        Probe("dark-theme-entity-present",root+theme+BUTTON_CSS,blue_button,
              '<main data-bs-theme="da&#x72;k">','</main>',False,True),
        Probe("dark-theme-exact-value-case",root+theme+BUTTON_CSS,blue_button,
              '<main DATA-BS-THEME="DARK">','</main>',absence_count=1),
    ]

def chromium_check(chrome, probe: Probe) -> dict:
    ctx = chrome.new_context(viewport={"width": WIDTH,"height": HEIGHT}, java_script_enabled=False,
                             service_workers="block",offline=True)
    try:
        page = ctx.new_page()
        page.set_content(probe.fixture().decode(),wait_until="load")
        result = page.evaluate("""() => {
          const root = getComputedStyle(document.documentElement);
          const obs = n => {
            const r=n.getBoundingClientRect(), cs=getComputedStyle(n);
            const filters=[];
            for(let element=n;element;element=element.parentElement) {
              const filter=getComputedStyle(element).filter;
              if (filter!=='none') filters.push(filter);
            }
            return {label:n.textContent,rect:[r.x,r.y,r.width,r.height],
                    color:cs.backgroundColor,filters,basis:cs.getPropertyValue('--basis').trim()};
          };
          return {first_rule_declarations: document.styleSheets[0].cssRules[0].style.length,
            buttons:[...document.querySelectorAll('button')].map(obs),
            variable_observers:[...document.querySelectorAll('[data-var]')].map(n=>({
              name:n.dataset.var,root:root.getPropertyValue(n.dataset.var).trim(),
              observer:getComputedStyle(n).getPropertyValue('--captured').trim(),
            }))};
        }""")
        png = Image.open(BytesIO(page.screenshot(timeout=5000))).convert("RGB")
    finally:
        ctx.close()
    assert [r["name"] for r in result["variable_observers"]]==list(probe.roster)
    if probe.roster: assert result["first_rule_declarations"]==len(probe.roster)==117
    for row in result["variable_observers"]:
        assert row["root"]==row["observer"], row
    for b, row in zip(probe.buttons,result["buttons"],strict=True):
        assert row["label"]==b.label
        x,y,w,h = row["rect"]
        assert (w,h)==(b.width,30), (probe.name,b,row)
        assert row["color"]=="rgb("+", ".join(map(str,rgb(b.color)))+")",(probe.name,b,row)
        assert row["filters"]==(["invert(1)"] if probe.filter_applied else []), (probe.name,row)
        px = png.getpixel((round(x)+4,round(y)+4))
        expected_pixel = tuple(255-c for c in rgb(b.color)) if probe.filter_applied else rgb(b.color)
        assert px==expected_pixel, (probe.name,b,px,expected_pixel)
        row["interior_pixel"]=px
        if probe.name.startswith("local-"): assert row["basis"]=="90px"
    return result

def native_check(exe: Path, probe: Probe, *, baseline: bool) -> dict:
    proc = subprocess.run([str(exe),"snapshot","--certify-static","--viewport",str(WIDTH),str(HEIGHT)],
                          input=probe.fixture(),capture_output=True,timeout=12)
    if proc.returncode:
        error = proc.stderr.decode().strip()
        assert not proc.stdout and proc.returncode==1, (probe.name,proc.returncode,error)
        if not baseline: assert not probe.expects_frame and "CSS admission" in error, (probe.name,error)
        return {"exit":proc.returncode,"error":error,"emitted_frame":False}
    assert not proc.stderr, (probe.name,proc.stderr)
    if not baseline: assert probe.expects_frame, (probe.name,"published uncertifiable frame")
    frame = json.loads(proc.stdout)
    svg = ET.fromstring(frame["svg"])
    shape_by_geom = {}
    for n in svg.iter():
        if n.tag.endswith("}rect") and all(f in n.attrib for f in ("x","y","width","height","fill")):
            key=tuple(float(n.attrib[f]) for f in ("x","y","width","height"))
            shape_by_geom.setdefault(key,[]).append(n.attrib["fill"].lower())
    matches = []
    for b, action in zip(probe.buttons,frame["actions"],strict=True):
        assert action["name"]==b.label,(b,action)
        key = tuple(float(action["rect"][k]) for k in ("x","y","width","height"))
        assert key[2:]==(b.width,30), (b,key)
        fills = shape_by_geom.get(key,[])
        assert any(fill.startswith("#") and rgb(fill)==rgb(b.color) for fill in fills), (b,key,fills)
        matches.append({"label":b.label,"action_rect":key,"svg_color":b.color})
    cert=frame["certificate"]
    assert cert["scope"]=="static-css-admission-v1"
    assert cert.get("document_sha256")==sha(probe.fixture())
    if not baseline and probe.min_retained is not None:
        assert cert["custom_declarations_retained"]>=probe.min_retained,(probe.name,cert)
        assert cert["custom_declarations_examined"]>=probe.min_retained,(probe.name,cert)
    if not baseline and probe.absence_count is not None:
        assert cert["rules_proven_absent"]==probe.absence_count,(probe.name,cert)
    return {"exit":0,"emitted_frame":True,"paints":matches,"certificate":cert}

def main() -> None:
    p = argparse.ArgumentParser(description=__doc__)
    for k in ("chromium","source","native","output"):
        p.add_argument("--"+k,type=lambda v:Path(v).resolve(),required=True)
    p.add_argument("--baseline",action="store_true",help="Record prior capacity without insisting on the new outcomes.")
    a = p.parse_args()
    source = a.source.read_bytes()
    if sha(source)!=BOOTSTRAP_SHA or sha(a.chromium.read_bytes())!=CHROMIUM_SHA:
        raise ValueError("Unexpected source or reference executable")
    rule = re.search(rb":root,\[data-bs-theme=light\]\{([^{}]+)\}",source)
    assert rule and rule.start()==ROOT_OFFSET
    # The frozen Bootstrap declaration list has no semicolon in value tokens.
    variables = [tuple(s.split(":",1)) for s in rule[1].decode().split(";")]
    assert len(variables)==117 and all(k.startswith("--") for k,_ in variables)
    rows=[]
    with sync_playwright() as pw:
        chrome=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
           args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        try:
            for probe in make_probes(rule[0].decode(),variables):
                c=chromium_check(chrome,probe)
                n=native_check(a.native,probe,baseline=a.baseline)
                rows.append({"id":probe.name,"expected_native_frame":probe.expects_frame,
                    "document_sha256":sha(probe.fixture()),"chromium":c,"native":n})
        finally:
            chrome.close()
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps({"scope":"Pinned exact first Bootstrap root rule and owned static controls. Native SVG/action paint vs independent Chromium pixels; 117 references and receipt counts do not individually assert 117 native computed values. Not a Dashboard render.",
        "bootstrap_sha256":BOOTSTRAP_SHA,"root_offset":ROOT_OFFSET,"root_rule_sha256":sha(rule[0]),
        "chromium_sha256":CHROMIUM_SHA,"native_sha256":sha(a.native.read_bytes()),"baseline":a.baseline,"rows":rows},indent=2)+"\n")
    print(f"{len(rows)} controls: {sum(r['native']['emitted_frame'] for r in rows)} native pages / "
          f"{sum(len(r['native'].get('paints',[])) for r in rows)} measured paints; "
          f"{sum(not r['native']['emitted_frame'] for r in rows)} refused.")

if __name__ == "__main__":
    main()
