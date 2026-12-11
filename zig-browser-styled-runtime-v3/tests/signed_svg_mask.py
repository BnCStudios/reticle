"""Integral mask translation through the native snapshot CLI. Optional pinned Chrome."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET

CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"


def document(view, mode, dx=0, dy=0):
    def box(x, y, w, h):
        return f'x="{x-dx}" y="{y-dy}" width="{w}" height="{h}"'

    return ('<!doctype html><html><head><style>body{margin:0;background:rgb(19 113 236)}'
            'svg{width:24px;height:24px;position:absolute;overflow:hidden;left:17px;top:13px}'
            f'</style></head><body><svg viewBox="{view}"><defs><mask id=m {box(-1,-1,23,24)} '
            f'maskUnits=userSpaceOnUse maskContentUnits=userSpaceOnUse style="mask-type:{mode}">'
            f'<rect {box(0,2,21,16)} fill="rgb(255 255 255)"/>'
            f'<rect {box(8,6,12,14)} fill="rgb(0 0 0 / 0.5)"/>'
            f'<rect {box(10,3,8,7)} fill="rgb(255 255 255 / 0.5)"/></mask></defs>'
            f'<rect {box(2,0,22,24)} fill=white mask="url(#m)"/></svg></body></html>')


def snapshot(binary, html, refusal=None):
    result = subprocess.run([binary, "snapshot", "--certify-static", "--fixed-first-frame",
                             "--standards-body-flow", "--viewport", "96", "68"],
                            input=html.encode(), capture_output=True, timeout=15)
    if refusal:
        if result.returncode != 1 or result.stdout or refusal not in result.stderr:
            raise AssertionError((html, result.stderr))
        return
    if result.returncode:
        raise AssertionError((html, result.stderr))
    frame = json.loads(result.stdout)
    if frame["certificate"]["document_sha256"] != hashlib.sha256(html.encode()).hexdigest():
        raise AssertionError("wrong document")
    image, = ET.fromstring(frame["svg"]).findall(".//{http://www.w3.org/2000/svg}image")
    if (image.get("data-kind") != "native-integral-svg-mask" or
            tuple(int(image.attrib[k]) for k in ("x", "y", "width", "height")) != (17, 13, 24, 24)):
        raise AssertionError("translated host instead of user space")
    return frame["svg"]


def cases(binary, page=None):
    frames = set()
    for dx, dy in [(-1, -1), (2, -3), (-4, 5), (-1, 7), (7, 1), (0, 0)]:
        for mode in ("alpha", "luminance"):
            view = "-1, 7, 24, 24" if (dx, dy) == (-1, 7) else f"{dx} {dy} 24 24"
            html = document(view, mode)
            svg = snapshot(binary, html)
            # Equivalent zero-origin control, translated in SVG user space.
            if svg != snapshot(binary, document("0 0 24 24", mode, dx, dy)):
                raise AssertionError((view, mode))
            frames.add(svg)
            if page:
                page.set_content(html)
                oracle = page.screenshot()
                page.set_content("<!doctype html><style>body{margin:0}</style>" + svg)
                if page.screenshot() != oracle:
                    raise AssertionError((view, mode, "Chrome raster mismatch"))
    if len(frames) != 12:
        raise AssertionError("fixture translations or mask modes collapsed")
    for view in ("0.5 0 24 24", "-1 0 24 28", "0 -33 24 24", "-40 0 24 24"):
        snapshot(binary, document(view, "luminance"), refusal=b"IntegralSvgMask")
    html = document("-1 -1 24 24", "luminance")
    for old, new in [('x="0" y="2"', 'x="-33" y="2"'), ('x="0" y="2"', 'x="35" y="2"'),
                     ("maskUnits=userSpaceOnUse", "maskUnits=objectBoundingBox"),
                     ("overflow:hidden", "overflow:visible"), ("url(#m)", "url(#M)")]:
        snapshot(binary, html.replace(old, new), refusal=b"IntegralSvgMask")
    snapshot(binary, html.replace("left:17px", "opacity:.5;left:17px"),
             refusal=b"UnprovedCalibratedPeelScope")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("binary", type=Path)
    p.add_argument("--chromium", type=Path)
    a = p.parse_args()
    if a.chromium:
        if hashlib.sha256(a.chromium.read_bytes()).hexdigest() != CHROME:
            p.error("Chromium pin mismatch")
        from playwright.sync_api import sync_playwright
        with sync_playwright() as pw:
            browser = pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True)
            page = browser.new_page(offline=True, java_script_enabled=False, service_workers="block",
                                    viewport={"width": 96, "height": 68})
            cases(a.binary, page)
            browser.close()
    else:
        cases(a.binary)
    print("12 integral SVG mask translations and 10 atomic refusals verified")
