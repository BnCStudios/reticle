"""Check keyframes registration and inert paint without implying animation support."""
from __future__ import annotations

import argparse
from dataclasses import dataclass
from hashlib import sha1, sha256
import json
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET

from playwright.sync_api import sync_playwright

BOOTSTRAP_SHA256 = "9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"
WPT_PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CHROMIUM_SHA256 = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
STATIC = "#123456"
STYLE = "button{background:" + STATIC + ";width:120px;height:40px;padding:0;border-width:0}"
PULSE = "@keyframes pulse{from{background-color:#8a0033}to{background-color:#8a0033}}"
ACTIVE_LONG = "animation-name:pulse;animation-duration:2s;animation-delay:-1s;animation-play-state:paused"
ACTIVE_SHORT = "animation:2s linear -1s paused pulse"
NATIVE_STRICT_ERRORS = {"InvalidKeyframes", "UnsupportedKeyframes", "KeyframesLimit", "InvalidSyntax", "UnsupportedAtRule"}
NATIVE_ACTIVE_ERRORS = {"UnsupportedAnimation", "UnsupportedProperty", "UnsupportedValue", "ActiveAnimationUnsupported", "UnsupportedActiveAnimation", "UnsupportedKeyframes"}

def sha(raw: bytes) -> str:
    return sha256(raw).hexdigest()

@dataclass(frozen=True)
class Case:
    name: str
    lane: str
    rules: str
    names: tuple[str, ...]
    animation: str = ""
    inline: bool = False
    sources: tuple[dict, ...] = ()
    chrome_frames: tuple[int, ...] | None = None

    def fixture(self) -> bytes:
        sheet = "" if self.inline or not self.animation else "button{" + self.animation + "}"
        attr = ' style="' + self.animation + '"' if self.inline else ""
        return ("<!doctype html><style>" + STYLE + self.rules + sheet +
                "</style><button" + attr + ">Check</button>").encode()

def bootstrap_cases(source: Path) -> list[Case]:
    raw = source.read_bytes()
    if sha(raw) != BOOTSTRAP_SHA256:
        raise ValueError("Unexpected Bootstrap input bytes")
    snippets = []
    for match in re.finditer(rb"@keyframes\s+([a-zA-Z0-9_-]+)\s*\{", raw):
        depth, end = 1, match.end()
        while depth:
            ch = raw[end]
            depth += int(ch == 123) - int(ch == 125)
            end += 1
        rule = raw[match.start():end]
        if any(c in rule for c in (b"<", b"'", b'"', b"/")):
            raise ValueError("Unanticipated syntax for extraction")
        name = match[1].decode("ascii")
        snippets.append((name, rule.decode("ascii"), {
            "stylesheet_sha256": BOOTSTRAP_SHA256,
            "offset": match.start(), "end": end, "rule_sha256": sha(rule),
        }))
    expected = ("progress-bar-stripes", "spinner-border", "spinner-grow", "placeholder-glow", "placeholder-wave")
    if tuple(s[0] for s in snippets) != expected:
        raise ValueError("Frozen Bootstrap rule roster changed")
    return [Case("bootstrap-" + name, "inert", rule, (name,), sources=(src,))
            for name, rule, src in snippets] + [
        Case("bootstrap-all-five", "inert", "".join(s[1] for s in snippets), expected,
             sources=tuple(s[2] for s in snippets), chrome_frames=(1, 1, 2, 1, 1)),
    ]

def wpt_cases(git: Path, source: Path) -> list[Case]:
    cases = []
    for filename, name, frames in (
        ("animation-multiple-from-to-keyframes-with-only-timing-function.html", "multiple-from-to-keyframes", 3),
        ("keyframes-unrelated-custom-property.html", "test", 3),
    ):
        fixture = "css/css-animations/" + filename
        raw = (source / fixture).read_bytes()
        blob = subprocess.check_output(["git","-C",str(git),"rev-parse",WPT_PIN+":"+fixture],text=True).strip()
        if sha1(b"blob "+str(len(raw)).encode()+b"\0"+raw,usedforsecurity=False).hexdigest() != blob:
            raise ValueError("Unexpected WPT blob")
        rule = re.search(rb"@keyframes\s+"+name.encode()+rb"\s*\{.*?^  ?}",raw,re.S|re.M)
        if not rule:
            # Some WPT files put the outer brace at column 1.
            rule = re.search(rb"@keyframes\s+"+name.encode()+rb"\s*\{.*?^}",raw,re.S|re.M)
        if not rule: raise ValueError("Missing anchored keyframes rule")
        projection = rule[0]
        cases.append(Case("wpt-projected-"+name, "inert", projection.decode(), (name,), chrome_frames=(frames,),
                          sources=({"wpt_path":fixture,"wpt_blob":blob,"wpt_revision":WPT_PIN,
                                    "rule_sha256":sha(projection)},)))
    return cases

def fixtures(source: Path) -> list[Case]:
    return bootstrap_cases(source) + [
        Case("plain-reference", "inert", "", ()),
        Case("aliases-plus-comma-list", "inert",
             "@keyframes p{FROM, 25%, 50%{opacity:0.5} TO{opacity:1}}", ("p",), chrome_frames=(2,)),
        Case("duplicate-offsets-still-inert", "inert",
             "@keyframes duplicate{50%{opacity:0.5}50%{opacity:.9}to{opacity:1}}", ("duplicate",), chrome_frames=(3,)),
        Case("fractional-offset-inactive", "inert",
             "@keyframes fraction{25.5%{opacity:.5}74.25%{opacity:.75}}", ("fraction",), chrome_frames=(2,)),
        Case("animation-definition-inside-active-media", "inert",
             "@media (min-width:640px){@keyframes local{from{opacity:0}to{opacity:1}}}", ("local",)),
        Case("bad-offset-recovery", "inert",
             "@keyframes k{101%{background:#8a0033}}", ("k",), chrome_frames=(0,)),
        Case("bad-keyword-recovery", "inert",
             "@keyframes k{middle{background:#8a0033}to{color:white}}", ("k",), chrome_frames=(1,)),
        Case("invalid-selector-list-drops-whole-frame", "inert",
             "@keyframes k{from, middle{background:#8a0033}to{color:white}}", ("k",), chrome_frames=(1,)),
        Case("escaped-name-not-in-native-profile", "invalid",
             r"@keyframes n\61me{from{opacity:0}to{opacity:1}}", ("name",), chrome_frames=(2,)),
        Case("invalid-missing-name", "invalid",
             "@keyframes {to{color:white}}", (), chrome_frames=()),
        Case("active-longhand-fails-closed", "active", PULSE, ("pulse",), ACTIVE_LONG),
        Case("active-shorthand-fails-closed", "active", PULSE, ("pulse",), ACTIVE_SHORT),
        Case("active-inline-fails-closed", "active", PULSE, ("pulse",), ACTIVE_LONG, inline=True),
    ]

def css_rules_and_paint(browser, fixtures: list[Case]) -> dict:
    js = """() => {
      const target=document.querySelector('button'), style=getComputedStyle(target);
      function collect(rules) { const out=[]; for(const r of rules) {
        if (r instanceof CSSKeyframesRule) out.push({name:r.name,frames:r.cssRules.length,keys:[...r.cssRules].map(f=>f.keyText)});
        else if (r.cssRules) out.push(...collect(r.cssRules));
      } return out; }
      const rect=target.getBoundingClientRect();
      return {color:style.backgroundColor,width:rect.width,height:rect.height,
              keyframes:collect(document.styleSheets[0].cssRules),
              computed_animation:style.animationName,active_count:target.getAnimations().length};
    }"""
    result = {}
    for case in fixtures:
        ctx = browser.new_context(viewport={"width":640,"height":240}, java_script_enabled=False,
                                  service_workers="block",offline=True)
        try:
            page = ctx.new_page()
            page.set_content(case.fixture().decode(), wait_until="load")
            chrome = page.evaluate(js)
        finally:
            ctx.close()
        assert [k["name"] for k in chrome["keyframes"]] == list(case.names), (case.name, chrome)
        if case.chrome_frames is not None:
            assert [k["frames"] for k in chrome["keyframes"]] == list(case.chrome_frames), (case.name, chrome)
        assert (chrome["width"],chrome["height"]) == (120,40), (case.name, chrome)
        if case.lane == "active":
            assert chrome["color"] == "rgb(138, 0, 51)" and chrome["active_count"] == 1, (case.name, chrome)
        else:
            assert chrome["color"] == "rgb(18, 52, 86)" and chrome["active_count"] == 0, (case.name, chrome)
        result[case.name] = chrome
    return result

def native_observe(native: Path, case: Case, *, baseline: bool) -> dict:
    proc = subprocess.run([str(native), "snapshot", "--viewport", "640", "240"], input=case.fixture(),
                          capture_output=True, timeout=8)
    if proc.returncode:
        err = proc.stderr.decode().strip().removeprefix("zig-styled-browser: ")
        assert proc.returncode == 1 and not proc.stdout, (case.name, proc.returncode, err)
        if not baseline:
            expected = NATIVE_STRICT_ERRORS if case.lane == "invalid" else NATIVE_ACTIVE_ERRORS
            assert case.lane != "inert" and err in expected, (case.name, err, expected)
        return {"exit":proc.returncode, "error":err, "emitted_frame":False}
    if not baseline:
        assert case.lane == "inert", (case.name,"strict snapshot unexpectedly painted")
    assert not proc.stderr, (case.name,proc.stderr)
    frame = json.loads(proc.stdout)
    root = ET.fromstring(frame["svg"])
    rects = [node for node in root.iter() if node.get("fill") == STATIC and node.tag.endswith("}rect")]
    assert len(rects) == 1 and len(frame["actions"]) == 1, (case.name,frame["actions"])
    action = frame["actions"][0]["rect"]
    rendered = rects[0]
    dims = tuple(float(rendered.attrib[k]) for k in ("width","height"))
    assert dims == (120,40) and (action["width"],action["height"]) == dims, (case.name, action, dims)
    return {"exit":0,"emitted_frame":True,"color":STATIC,"width":dims[0],"height":dims[1]}

def main() -> None:
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("chromium","native","source","output"):
        p.add_argument("--"+arg, type=lambda n:Path(n).resolve(), required=True)
    p.add_argument("--wpt-git",type=Path)
    p.add_argument("--wpt-source",type=Path)
    p.add_argument("--baseline",action="store_true",help="Record superseded native failures without asserting new behavior.")
    a = p.parse_args()
    if sha(a.chromium.read_bytes()) != CHROMIUM_SHA256:
        raise ValueError("Unexpected reference executable")
    probes = fixtures(a.source)
    if bool(a.wpt_git) != bool(a.wpt_source): p.error("--wpt-git and --wpt-source must be used together")
    if a.wpt_git: probes.extend(wpt_cases(a.wpt_git,a.wpt_source))
    with sync_playwright() as pw:
        b = pw.chromium.launch(executable_path=str(a.chromium), chromium_sandbox=True,
            args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        try:
            chromium = css_rules_and_paint(b,probes)
        finally:
            b.close()
    rows = []
    for probe in probes:
        native = native_observe(a.native,probe,baseline=a.baseline)
        rows.append({"id":probe.name,"lane":probe.lane,"html_sha256":sha(probe.fixture()),
                     "source_projections":probe.sources,"chromium":chromium[probe.name],"native":native})
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps({"scope":"Owned static fixtures with exact Bootstrap and optional pinned WPT keyframes projections (not full WPT tests). Paint is only compared for inert definitions. Chromium active animation is measured, native must reject; no Dashboard render.",
                   "baseline":a.baseline,"chromium_sha256":CHROMIUM_SHA256,"native_sha256":sha(a.native.read_bytes()),"rows":rows},indent=2)+"\n")
    print(f"{len(rows)} controls: {sum(r['lane']=='inert' and r['native']['emitted_frame'] for r in rows)} inert paints; "
          f"{sum(r['lane']=='active' and not r['native']['emitted_frame'] for r in rows)} active failures closed.")

if __name__ == "__main__":
    main()
