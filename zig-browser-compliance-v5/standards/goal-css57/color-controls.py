#!/usr/bin/env python3
"""Owned, separate Chromium controls for typed color values and native pixels."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import tempfile
from PIL import Image
from playwright.sync_api import sync_playwright

CHROMIUM = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
COLOR = (
    ("srgb-premultiplied", "color-mix(in srgb, rgb(255 0 0 / .25), blue)", "black"),
    ("linear-light", "color-mix(in srgb-linear, black, white)", "black"),
    ("p3", "color-mix(in display-p3, color(display-p3 .4 .1 .2), color(display-p3 .8 .9 .2))", "black"),
    ("lc-hue-shorter", "color-mix(in oklch shorter hue, oklch(.55 .1 310), oklch(.7 .12 20))", "black"),
    ("hsl-hue-longer", "color-mix(in hsl longer hue, hsl(40deg 50% 50%), hsl(60deg 50% 50%))", "black"),
    ("hwb-hue-decreasing", "color-mix(in hwb decreasing hue, hwb(50 20% 35%), hwb(340 15% 45%))", "black"),
    ("gamut-retained", "hwb(from color(srgb 1.2 -.3 -.1) h w b)", "black"),
    ("missing-alpha", "color-mix(in srgb, rgb(255 0 0 / none), rgb(0 0 255 / .5))", "black"),
    ("inherited-color-relative", "rgb(from currentcolor calc(r / 2) g b / alpha)", "#4488aa"),
    ("nested-alpha", "alpha(from rgb(from currentcolor r calc(g * .5) b) / .4)", "#4488aa"),
    ("contrast-757575", "contrast-color(#757575)", "black"),
    ("contrast-767676", "contrast-color(#767676)", "black"),
    ("contrast-nested", "contrast-color(contrast-color(rebeccapurple))", "black"),
)
PAINT = (
    ("linear-light", "#eaeaea", "background:color-mix(in srgb-linear, black,white)"),
    ("hsl-longer", "#eaeaea", "background:color-mix(in hsl longer hue,hsl(40deg 50% 50%),hsl(60deg 50% 50%))"),
    ("currentcolor-relative", "#336699", "background:rgb(from currentcolor r calc(g / 2) b)"),
    ("child-rebinds-background", "#336699", "background:color-mix(in srgb, currentcolor, white)"),
    ("nested-color-references-parent", "#336699", "color:color-mix(in srgb,currentcolor,white);background:currentcolor"),
    ("deterministic-contrast", "#757575", "background:contrast-color(currentcolor)"),
)
NUMBER = re.compile(r"[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?")
VIEW = (120, 100)

def color_close(x, y):
    if NUMBER.sub("#", x) != NUMBER.sub("#", y):
        return False
    return all(abs(float(a)-float(b)) <= 0.00013 for a,b in zip(NUMBER.findall(x), NUMBER.findall(y), strict=True))

def run(path, content, *args):
    p = subprocess.run([str(path), *args], input=content, capture_output=True, timeout=20)
    if p.returncode != 0 or p.stderr:
        raise ValueError(f"Native refusal {p.returncode}: {p.stderr[:2000]!r}")
    return json.loads(p.stdout)

def frame(engine, html):
    frame = run(engine, html.encode(), "snapshot", "--viewport", *(str(i) for i in VIEW),
                "--certify-static", "--standards-body-flow", "--recover-static-html")
    with tempfile.TemporaryDirectory(prefix="v57-color-control-") as tmp:
        source = Path(tmp) / "scene.svg"
        image = Path(tmp) / "scene.png"
        source.write_text(frame["svg"])
        subprocess.run(["/usr/bin/inkscape", "-o", str(image), str(source)], capture_output=True, check=True, timeout=20)
        rgb = Image.open(image).convert("RGB")
        assert rgb.size == VIEW
        return rgb

def main():
    a = argparse.ArgumentParser(description=__doc__)
    for flag in ("native", "probe", "chromium", "output"):
        a.add_argument("--"+flag, type=Path, required=True)
    args = a.parse_args()
    assert sha256(args.chromium.read_bytes()).hexdigest() == CHROMIUM
    data = []
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(args.chromium), headless=True, chromium_sandbox=True, args=[
            "--disable-background-networking", "--disable-sync", "--no-first-run",
            "--host-resolver-rules=MAP * ~NOTFOUND"])
        ctx = browser.new_context(viewport={"width":VIEW[0], "height":VIEW[1]}, device_scale_factor=1, service_workers="block")
        ctx.route("**/*", lambda route: route.abort())
        page = ctx.new_page()
        page.set_content("<!doctype html><div id='parent'><div id='target'></div></div>")
        for key, value, current in COLOR:
            observed = run(args.probe, "\0".join(("computed", value, current, "16","light","")).encode())
            chrome = page.evaluate("""([v,c]) => {
                const parentNode = document.getElementById('parent');
                let t = document.getElementById('target');
                parentNode.style.color = c; t.style.color = ''; t.style.color = v;
                if (!t.style.color) throw new Error('Color rejected');
                return getComputedStyle(t).color;
            }""", [value,current])
            data.append(dict(name=key, mode="value",source=value,native=observed,chromium=chrome,
                             match=observed["status"]=="valid" and color_close(observed["serialized"],chrome)))
        for key, color, style in PAINT:
            inner = ('<div style="width:30px;height:30px;color:green;background:inherit"></div>'
                     if key == "child-rebinds-background" else "")
            html = ('<!doctype html><style>body{margin:0;background:white}'
                    '.outer{width:60px;height:60px}</style>'
                    f'<div class="outer" style="color:{color};{style}">{inner}</div>')
            page.set_content(html)
            chrome = Image.open(BytesIO(page.screenshot())).convert("RGB")
            zig = frame(args.native, html)
            assert chrome.size == zig.size == VIEW
            expected, actual = chrome.tobytes(), zig.tobytes()
            data.append(dict(name=key,mode="pixel",test_sha256=sha256(html.encode()).hexdigest(),
                             native_sha256=sha256(actual).hexdigest(),chromium_sha256=sha256(expected).hexdigest(),
                             native_points=[zig.getpixel(p) for p in [(2,2),(40,40),(80,80)]],
                             chromium_points=[chrome.getpixel(p) for p in [(2,2),(40,40),(80,80)]],match=actual==expected))
        browser.close()
    report = dict(chromium_sha256=CHROMIUM,native_sha256=sha256(args.native.read_bytes()).hexdigest(),
                  probe_sha256=sha256(args.probe.read_bytes()).hexdigest(),results=data,
                  count=len(data),matched=sum(x["match"] for x in data))
    args.output.write_text(json.dumps(report,indent=2)+"\n")
    print(report["matched"], "/", report["count"])
    return 0 if report["matched"] == report["count"] else 1

if __name__ == "__main__":
    raise SystemExit(main())
