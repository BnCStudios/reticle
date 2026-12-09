"""Cross-engine paint and used-geometry tests for explicit grid fr minima."""
from __future__ import annotations
import argparse
import hashlib
import json
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from xml.etree import ElementTree
from PIL import Image
from playwright.sync_api import sync_playwright

FLAGS = ("--certify-static", "--standards-body-flow")
PORT = "http://127.0.0.1:21835"
SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
VPS = {"width": 400, "height": 120}
TEMPLATE = """<!doctype html><meta charset="utf-8">{linked}<style>
body{{margin:0}} #grid{{display:grid;background:red;{tracks}}}
#a{{background:blue;{style_a}}} #b{{display:block;background:lime;{style_b}}}</style>
<div id="grid"><div id="a">{label}</div>{mark}</div>"""
ASSETS = '<link rel="stylesheet" href="/fonts/ahem.css">'
BUTTON = '<button id="b"></button>'
LEAF = '<div id="b"></div>'


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def raw(**updates):
    default = dict(linked="", tracks="width:160px;grid-template-columns:1fr minmax(auto,1fr);grid-template-rows:24px",
                   style_a="width:100px", style_b="", label="", mark=LEAF)
    return TEMPLATE.format(**(default | updates))


CASES = {
    "specified_size_min": (raw(), [100, 0, 60, 24]),
    "equal_fixed_min_control": (raw(tracks="width:160px;grid-template-columns:minmax(0,1fr) minmax(0,1fr);grid-template-rows:24px",
                                    style_a="width:60px"), [80, 0, 80, 24]),
    "explicit_min": (raw(style_a="min-width:100px"), [100, 0, 60, 24]),
    "repeat_negative_last": (raw(tracks="width:180px;grid-template-columns:repeat(3,1fr);grid-template-rows:24px;column-gap:6px",
                                 style_a="width:72px", style_b="grid-column:-2 / -1"), [132, 0, 48, 24]),
    "negative_line_and_action": (raw(tracks="width:180px;grid-template-columns:repeat(3,1fr);grid-template-rows:24px;column-gap:6px",
                                 style_a="width:72px", style_b="grid-column:-2 / -1;width:20px;height:18px;padding:0;border:0",
                                 mark=BUTTON), [132, 0, 20, 18]),
    "definite_row_auto_min": (raw(tracks="width:160px;height:100px;grid-template-columns:160px;grid-template-rows:1fr 1fr",
                                  style_a="height:60px"), [0, 60, 160, 40]),
    "real_text_min_with_padding": (raw(linked=ASSETS, label="XXXXXX",
                                       style_a="font:20px/20px Ahem;color:white;padding-left:4px"), [124, 0, 36, 24]),
}
BAD = {
    "auto_repeat": raw(tracks="width:160px;grid-template-columns:repeat(auto-fill, 10px);grid-template-rows:24px"),
    "negative_line_implicit": raw(style_b="grid-column:-4 / -2"),
    "indefinite_fractional_rows": raw(tracks="width:160px;grid-template-columns:160px;grid-template-rows:1fr 1fr"),
    "nonzero_spanning_contribution": raw(style_a="grid-column:1 / span 2;width:100px",
                                          tracks="width:160px;grid-template-columns:1fr 1fr;grid-template-rows:24px 24px"),
}


def pixels(p):
    with Image.open(p) as image:
        assert image.size == (400, 120)
        return image.convert("RGB").tobytes()


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for required in ["candidate", "chrome", "fonts", "output"]:
        p.add_argument("--" + required, type=Path, required=True)
    a = p.parse_args()
    exe = a.candidate.resolve(strict=True)
    chrome = a.chrome.resolve(strict=True)
    fonts = a.fonts.resolve(strict=True)
    css, font = fonts / "ahem.css", fonts / "Ahem.ttf"
    assert sha(chrome) == SHA
    ahem = ("--recover-static-html", "--font-regular", "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
            "--wpt-ahem-css", str(css), "--wpt-ahem-font", str(font))
    def native(source, linked=False):
        return subprocess.run([str(exe), "snapshot", "--viewport", "400", "120", *FLAGS, *(ahem if linked else ())],
                              input=source.encode(), capture_output=True, timeout=8)
    cases = {}
    with sync_playwright() as pw, TemporaryDirectory(prefix="grid-auto-proof-") as temp:
        browser = pw.chromium.launch(executable_path=str(chrome), headless=True, chromium_sandbox=True,
            args=["--disable-background-networking", "--disable-sync", "--no-first-run", "--no-default-browser-check",
                  "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
        try:
            for name, (source, expected) in CASES.items():
                linked = ASSETS in source
                result = native(source, linked)
                assert result.returncode == 0, (name, result.stderr)
                report = json.loads(result.stdout)
                actual, = [e for e in ElementTree.fromstring(report["svg"]).iter("{http://www.w3.org/2000/svg}rect")
                           if e.get("fill") == "#00ff00"]
                keys = ["x", "y", "width", "height"]
                paint = {field: float(actual.get(field)) for field in keys}
                assert list(paint.values()) == expected, (name, paint, expected)
                if BUTTON in source:
                    action, = report["actions"]
                    assert action["rect"] == paint
                page = browser.new_page(viewport=VPS, java_script_enabled=False, service_workers="block")
                fetched=[]
                def route(r):
                    if r.request.url == PORT + "/grid.html":
                        r.fulfill(status=200, content_type="text/html", body=source)
                    elif linked and r.request.url == PORT + "/fonts/ahem.css":
                        fetched.append("ahem.css")
                        r.fulfill(status=200, content_type="text/css", body=css.read_bytes())
                    elif linked and r.request.url == PORT + "/fonts/Ahem.ttf":
                        fetched.append("Ahem.ttf")
                        r.fulfill(status=200, content_type="font/ttf", body=font.read_bytes())
                    else:
                        r.abort()
                page.route("**/*", route)
                page.goto(PORT + "/grid.html", wait_until="networkidle")
                assert page.locator("#b").bounding_box() == paint, (name, page.locator("#b").bounding_box(), paint)
                if linked:
                    assert fetched == ["ahem.css", "Ahem.ttf"], fetched
                nsvg, npng, cpng = [Path(temp)/file for file in ("native.svg", "native.png", "chrome.png")]
                nsvg.write_text(report["svg"])
                subprocess.run(["inkscape", str(nsvg), "--export-filename="+str(npng)], check=True, capture_output=True, timeout=8)
                page.screenshot(path=cpng)
                page.close()
                n, c = pixels(npng), pixels(cpng)
                assert n == c, name
                cases[name] = {"rect": paint, "exact_rgb": True, "rgb_sha256": hashlib.sha256(n).hexdigest(),
                               "linked_ahem_fetched": fetched,
                               "stable_action": next(iter(report["actions"]), None)}
        finally:
            browser.close()
    refused = {}
    for name, source in BAD.items():
        q = native(source)
        assert q.returncode == 1 and not q.stdout, (name, q.returncode, q.stdout)
        refused[name] = q.stderr.decode().splitlines()[-1]
    a.output.write_text(json.dumps({"authored_only": True, "chromium_sha256": SHA,
                                   "native_sha256": sha(exe),
                                   "exact_controls": cases, "atomic_refusals": refused}, indent=2)+"\n")
    print(f"{len(cases)} exact RGB/geometry controls; {len(refused)} atomic refusals")


if __name__ == "__main__":
    main()
