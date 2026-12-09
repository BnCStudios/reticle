"""Compare actual fixed-point vertical SVG paint to a sealed Chromium geometry workload."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from xml.etree import ElementTree as ET

from playwright.sync_api import sync_playwright

CHROMIUM_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
SVG = "{http://www.w3.org/2000/svg}"
SOURCE = """<!doctype html><html><head><style>
html {font-size:16px}
body {margin:0; font-family:system-ui; background:#fafbfc}
h1 {margin:0; width:200px; font-size:calc(1.375rem + 1.5vw);line-height:1.2;
    font-weight:500; color:#102030; background:#a1b2c3}
h1 {border-top:2px solid #123456; border-bottom:3px solid #654321}
@media(min-width:1200px) {h1 {font-size:2.5rem}}
div {width:100px;height:8px;background:#904080}
</style></head><body><h1 id=head>Wave</h1><div id=tail></div></body></html>"""
WIDTHS = (639, 640, 641, 642, 768, 1199, 1200, 1440)
HEIGHTS = (56, 96)

def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def pair_chromium(path):
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=str(path), headless=True, chromium_sandbox=True)
        try:
            context = browser.new_context(viewport={"width":96,"height":96}, offline=True)
            page = context.new_page()
            observations = {}
            for w in WIDTHS:
                for h in HEIGHTS:
                    page.set_viewport_size({"width":w, "height":h})
                    page.set_content(SOURCE)
                    observations[w,h] = page.evaluate("""() => {
                    const a = document.querySelector('h1'), b = document.querySelector('div');
                    return {size:parseFloat(getComputedStyle(a).fontSize),
                        head:a.getBoundingClientRect().height, marker:b.getBoundingClientRect().y};
                }""")
            return observations
        finally:
            browser.close()

def run():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("native","chromium","regular","bold","output"):
        p.add_argument("--"+key, required=True, type=Path)
    a = p.parse_args()
    assert sha(a.chromium.read_bytes()) == CHROMIUM_SHA
    chromium = pair_chromium(a.chromium.resolve())
    rows = []
    for width in WIDTHS:
        opts = [str(a.native.resolve()),"snapshot","--certify-static","--standards-body-flow",
                "--font-regular",str(a.regular.resolve()),"--font-bold",str(a.bold.resolve())]
        for height in HEIGHTS:
            cli = subprocess.run(opts + ["--viewport",str(width),str(height)],
                input=SOURCE.encode(),capture_output=True,timeout=6)
            assert cli.returncode == 0, (width, height, cli.stderr[:1200])
            frame = json.loads(cli.stdout)
            doc = ET.fromstring(frame["svg"])
            def color(tag, spec):
                return next(el for el in doc.iter(SVG+tag) if el.attrib.get("fill")==spec)
            heading = color("rect","#a1b2c3")
            marker = color("rect","#904080")
            bottom_edge = color("polygon","#654321")
            y_verts = [float(point.split(",")[1]) for point in bottom_edge.attrib["points"].split()]
            uses = [v for v in doc.iter(SVG+"use") if v.attrib.get("data-kind")=="trusted-glyph"]
            assert uses and all(v.attrib["href"].startswith("#nt1-") for v in uses)
            assert frame["actions"] == []
            tol = 0.000001
            want = chromium[width,height]
            assert abs(float(heading.attrib["y"])) <= tol
            assert abs(float(heading.attrib["height"]) - want["head"]) <= tol, (width, height, heading.attrib, want)
            assert abs(float(marker.attrib["y"]) - want["marker"]) <= tol, (width,height,marker.attrib,want)
            assert abs(max(y_verts) - want["head"]) <= tol
            assert abs(max(y_verts) - min(y_verts) - 3) <= tol
            assert abs(float(marker.attrib["height"]) - min(8, height-want["marker"])) <= tol
            rows.append({"width":width,"height":height,"chromium":want,"native": {
                "head_clipped_height":float(heading.attrib["height"]), "marker_y":float(marker.attrib["y"]),
                "bottom_edge_extent_px":[min(y_verts),max(y_verts)],"font_face":1
            },"svg_sha256":sha(frame["svg"].encode())})
    refused = subprocess.run(opts + ["--scroll","1"],input=SOURCE.encode(),capture_output=True,timeout=6)
    assert refused.returncode != 0 and not refused.stdout
    a.output.write_text(json.dumps({"scope":"Owned responsive heading and following block; geometry and actual SVG, not pixels",
        "source_sha256":sha(SOURCE.encode()),"native_sha256":sha(a.native.read_bytes()),
        "chromium_sha256":CHROMIUM_SHA,"cases":rows},indent=2)+"\n")
    print(f"{len(rows)} actual native frames matched Chromium vertical box geometry")

if __name__ == "__main__":
    run()
