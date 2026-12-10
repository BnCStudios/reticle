#!/usr/bin/env python3
"""Compare authored solid box fixtures through both actual frame entry points."""
import argparse
import hashlib
import json
import subprocess
import tempfile
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

p = argparse.ArgumentParser()
for key in ("chromium", "baseline", "candidate", "out"):
    p.add_argument("--" + key, required=True, type=Path)
a = p.parse_args()
base = "body{margin:0;background:white}main{display:flex}.tile{height:20px;flex:0 0 auto}.a{background:#dc322f}.b{background:#073642}.c{background:#859900}"
tiles = '<div class="tile a" id="one"></div><div class="tile b" id="two"></div><div class="tile c" id="three"></div>'
cases = [
    ("three-sixths", 1280, base + ".tile{width:16.66666667%}", "<main>" + tiles + "</main>"),
    ("narrow-parent", 1280, base + "main{width:600px}.tile{width:16.66666666%}", "<main>" + tiles + "</main>"),
    ("flex-wrap", 200, base + "main{flex-wrap:wrap;column-gap:3px;row-gap:2px}.tile{width:39.4%}", "<main>" + tiles + "</main>"),
    ("subpixel-block", 400, base + "main{display:block}.tile{width:25.13%}", "<main class='a tile' id=one></main>"),
]
for padded in (False, True):
    for width in (167, 167.25):
        css = base + f"main{{width:{width+(20 if padded else 0)}px}}.a{{width:60%;box-sizing:border-box}}.b,.c{{width:12.25px}}"
        if padded:
            css += ".a{padding-left:4px;padding-right:4px;border-left:2px solid black;border-right:2px solid black}"
        cases.append((f"basis-{padded}-{width}", 400, css, "<main>" + tiles + "</main>"))
def sha(data):
    return hashlib.sha256(data).hexdigest()
def native(binary, html, viewport, extra=()):
    flags = ["--certify-static", "--standards-body-flow", "--viewport", str(viewport), "160", *extra]
    return subprocess.run([binary, "snapshot", *flags], input=html, capture_output=True, timeout=15)
def rgb(p):
    return Image.open(p).convert("RGB").tobytes()
def format_html(css, body):
    return ("<!doctype html><meta charset=utf-8><style>" + css + "</style>" + body).encode()
rows = []
with tempfile.TemporaryDirectory() as tmp, sync_playwright() as w:
    tmp = Path(tmp)
    browser = w.chromium.launch(executable_path=str(a.chromium.resolve()), headless=True, chromium_sandbox=True)
    for name, width, css, body in cases:
        raw = format_html(css, body)
        b = native(a.baseline, raw, width, ["--fixed-first-frame"])
        no_fixed = native(a.candidate, raw, width)
        c = native(a.candidate, raw, width, ["--fixed-first-frame"])
        assert b.returncode != 0 and not b.stdout, (name, b.stderr, b.stdout)
        assert no_fixed.returncode != 0 and not no_fixed.stdout, (name, no_fixed.stderr, no_fixed.stdout)
        assert c.returncode == 0, (name, c.stderr)
        ctx = browser.new_context(offline=True, java_script_enabled=False, service_workers="block", viewport={"width":width,"height":160})
        ctx.route("**/*", lambda r: r.fulfill(status=200, content_type="text/html", body=raw) if r.request.url == "https://fixture.invalid/" else r.abort())
        page = ctx.new_page()
        assert page.goto("https://fixture.invalid/").ok
        cr = tmp/"ref.png"
        page.screenshot(path=cr)
        rects = page.evaluate("""() => [...document.querySelectorAll('.tile')].map(e => {
            const r=e.getBoundingClientRect();
            const s=getComputedStyle(e);
            return {id:e.id, x:r.x, y:r.y, width:r.width, height:r.height, sizing:s.boxSizing, color:s.backgroundColor};
        })""")
        ctx.close()
        svg = tmp/"native.svg"
        svg.write_text(json.loads(c.stdout)["svg"])
        png = tmp/"native.png"
        subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page",f"--export-width={width}","--export-height=160",f"--export-filename={png}"],check=True,capture_output=True,timeout=12)
        left, right = rgb(cr), rgb(png)
        assert left == right, (name, rects, sum(x!=y for x,y in zip(left,right)), sha(left), sha(right))
        rows.append(dict(name=name,html_sha256=sha(raw), viewport=[width,160], native_rgb_sha256=sha(right), chromium_rgb_sha256=sha(left), chromium_geometry=rects))
    browser.close()
a.out.write_text(json.dumps(dict(chromium_sha256=sha(a.chromium.read_bytes()),native_sha256=sha(a.candidate.read_bytes()),rows=rows),sort_keys=True,indent=2)+"\n")
