"""Compare the native grouped grid adapter with whole Chromium rectangles."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

from playwright.sync_api import sync_playwright

CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
VIEWPORTS = (768, 1024, 1280)
HEIGHTS = (48, 31, 36, 61, 20, 89, 25, 91, 48, 17, 64, 37, 51, 49, 43, 25, 54, 87)
STYLE = """*{box-sizing:border-box} body{margin:0}
section{display:grid;grid-template-columns:auto repeat(5,minmax(0,1fr));column-gap:24px;width:624px}
.badge > div{width:28px} .desc{grid-column:span 5/span 5}
.code{grid-column:1/-1;margin:3px 5px 7px 11px}
@media(min-width:1000px){section{row-gap:40px;width:864px}.desc{grid-column:span 2/span 2}.code{grid-column:span 3/span 3;margin:0}}
@media(min-width:1100px){section{width:calc(864px + 7/64*1px)}}
"""
READ = """()=>{const q=document.querySelector('section');
    const rect=e=>{const r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height].map(v=>v*64)};
    return [rect(q), [...q.children].map(rect)];}"""


def digest(value):
    return hashlib.sha256(value).hexdigest()


def chrome_rectangles(exe):
    markup = ("<!doctype html><style>" + STYLE + "</style><section>" +
              "".join(f'<div class="{("badge", "desc", "code")[i%3]}"><div style="height:{px}px"></div></div>'
                      for i, px in enumerate(HEIGHTS)) + "</section>")
    with sync_playwright() as p, p.chromium.launch(executable_path=exe, chromium_sandbox=True) as browser:
        page = browser.new_page(java_script_enabled=False)
        page.route("**/*", lambda r: r.abort())
        result = {}
        for width in VIEWPORTS:
            page.set_viewport_size({"width": width, "height": 800})
            page.set_content(markup, wait_until="load")
            result[width] = page.evaluate(READ)
    return result


def native_rectangles(zig, work):
    fixture = Path(__file__).resolve().with_name("grouped_grid_fixture.zig")
    checkout = fixture.parents[3]
    step = checkout / "zig-browser-css-intake/src/step_triplet_grid.zig"
    layout = checkout / "zig-browser-layout/layout.zig"
    run = subprocess.run([zig, "test", "-O", "ReleaseSafe", "-fno-llvm", "-fno-lld", "-fstrip",
                          "--cache-dir", work, "--dep", "step", "-Mroot=" + str(fixture),
                          "--dep", "layout", "-Mstep=" + str(step), "-Mlayout=" + str(layout)],
                         check=True, capture_output=True, text=True)
    result = {}
    for group in run.stderr.split("GRID ")[1:]:
        width, offer, height = map(int, group.splitlines()[0].split())
        if width in result:
            raise ValueError("duplicate viewport")
        result[width] = [[0, 0, offer, height], [list(map(int, row.split()))
                         for row in re.findall(r"^CELL ([0-9 ]+)$", group, re.M)]]
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium", required=True)
    p.add_argument("--zig", required=True)
    p.add_argument("--work", required=True)
    a = p.parse_args()
    if digest(Path(a.chromium).read_bytes()) != CHROME:
        raise ValueError("Chromium binary digest differs")
    reference = chrome_rectangles(a.chromium)
    native = native_rectangles(a.zig, a.work)
    if native != reference or set(reference) != set(VIEWPORTS) or any(len(r[1]) != 18 for r in reference.values()):
        raise ValueError({"chromium": reference, "native": native})
    print(json.dumps({"chromium_sha256": CHROME, "authored_viewports": VIEWPORTS,
                      "exact_item_rectangles": 54, "rectangles_sha256": digest(json.dumps(reference, sort_keys=True).encode()),
                      "site_frames_or_standards_credit": 0}, indent=2))


if __name__ == "__main__":
    main()
