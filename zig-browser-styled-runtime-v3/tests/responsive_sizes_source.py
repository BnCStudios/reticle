"""Focused same-input image sizing against stock Chromium and native observation.

This samples nine pinned WPT support tags under an authored HTML wrapper. It
is not a run of the parent WPT iframe or its harness. Other cases exercise the
exact sites' sizes values with deliberately different, local-only image URLs.
"""
import argparse
from hashlib import file_digest, sha256
from html import escape
import json
from pathlib import Path
import re
import subprocess
from urllib.parse import urlsplit

PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
SUPPORT = "html/semantics/embedded-content/the-img-element/sizes/support/sizes-iframed.sub.html"
SUPPORT_SHA = "0fc992c38c0848b1f5bc3b0bf120af90786421a968c065b2122bff140b6a6595"
PNG = {
    "/images/green-1x1.png": "f797a2937dfeb8252d06eb5bfaefa98c6c3eeea60952a038e3c6cc09038f0590",
    "/images/green-16x16.png": "51e43b49ba3b67dd83dafc23839a623055155d3cdb30ba9012d6fdb84edbbcb4",
}
ORIGIN = "https://image-sizes-fixture.invalid"
BASE = b"<!doctype html><meta charset=utf-8>\n"
POSITIVES = "e36 e36a e36c e36d e37 e37a e37b e37c e37d".split()
ARCHIVE = (("narrow-screen", "(max-width: 600px) 100vw, (max-width: 840px) 50vw, 342px",
            {600: 600, 601: 350, 840: 420, 841: 350}, [300, 350, 420, 600, 900]),
           ("bounded-viewport", "min(66vw, 960px)", {800: 600, 1280: 900, 1600: 960},
            [400, 600, 900, 960, 1200]),
           ("fixed-rounded-boundary", "min(640.1px, 100vw)", {640: 640, 641: 800},
            [640, 800]))


def require(ok, note):
    if not ok:
        raise ValueError(note)


def read_exact(path, digest):
    body = path.read_bytes()
    require(sha256(body).hexdigest() == digest, path)
    return body


def inventory(wpt):
    upstream = read_exact(wpt / SUPPORT, SUPPORT_SHA)
    allowed = {}
    stock_rows, stock_winners = [], []
    assets = {path: read_exact(wpt / path[1:], digest) for path, digest in PNG.items()}
    for key in POSITIVES:
        hit = [s for s in upstream.splitlines() if f"?{key} 50w".encode() in s]
        require(len(hit) == 1 and hit[0].startswith(b"<img ") and hit[0].endswith(b">"), key)
        stock_rows.append(hit[0])
        stock_winners.append(f"/images/green-1x1.png?{key}")
        for path, content in assets.items():
            allowed[f"{path}?{key}"] = content
    cases = {"positive-wpt-tags": (BASE + b"\n".join(stock_rows), 1000, stock_winners)}
    body = assets["/images/green-1x1.png"]
    for key, sizes, widths, candidates in ARCHIVE:
        for width, expected in widths.items():
            name = f"{key}-{width}"
            paths = [f"/authored/{name}-{n}.png" for n in candidates]
            for path in paths:
                allowed[path] = body
            srcset = ", ".join(f"{path} {n}w" for path, n in zip(paths, candidates))
            snippet = f'<img srcset="{srcset}" sizes="{escape(sizes, quote=True)}">'.encode()
            cases[name] = (BASE + snippet, width, [paths[candidates.index(expected)]])
    return cases, allowed


def chromium(executable, cases, assets):
    from playwright.sync_api import sync_playwright
    with executable.open("rb") as f:
        require(file_digest(f, "sha256").hexdigest() == CHROME, "Chromium pin")
    with sync_playwright() as p:
        b = p.chromium.launch(executable_path=str(executable), chromium_sandbox=True,
                              args=["--disable-background-networking"])
        try:
            for name, (source, width, expected) in cases.items():
                url = ORIGIN + "/" + name + ".html"
                page = b.new_page(viewport={"width": width, "height": 600}, device_scale_factor=1)
                held = []
                def handle(route):
                    r = route.request
                    if r.url == url and r.resource_type == "document":
                        return route.fulfill(status=200, body=source, headers={"Content-Type": "text/html;charset=utf-8",
                                             "Content-Security-Policy": "default-src 'none'; img-src 'self'"})
                    u = urlsplit(r.url)
                    key = u.path + ("?" + u.query if u.query else "")
                    if r.resource_type == "image" and r.url == ORIGIN + key and key in assets:
                        return route.fulfill(status=200, body=assets[key], headers={"Content-Type": "image/png",
                                             "Cache-Control": "no-store"})
                    held.append(r.url)
                    return route.abort()
                try:
                    page.route("**/*", handle)
                    page.goto(url, wait_until="load", timeout=12000)
                    got = page.evaluate("""async () => ({width:innerWidth,height:innerHeight,dpr:devicePixelRatio,
                        sources:await Promise.all(Array.from(document.images,
                            async i => [i.currentSrc, await i.decode().then(() => true, () => false)]))})""")
                    require(not held and (got["width"], got["height"], got["dpr"]) == (width, 600, 1), (name, held, got))
                    require(got["sources"] == [[ORIGIN + x, True] for x in expected], (name, got, expected))
                finally:
                    page.close()
        finally:
            b.close()


def native(executable, cases):
    for name, (source, width, expected) in cases.items():
        p = subprocess.run([executable, "inspect-image-sources", str(width), "1", "600"], input=source,
                           capture_output=True, timeout=12, check=True)
        report = json.loads(p.stdout)
        require(not p.stderr and report["source_sha256"] == sha256(source).hexdigest(), (name, p.stderr))
        require((report["viewport"], report["viewport_height"], report["dpr"]) == (width, 600, 1), name)
        require([x["selected"] for x in report["images"]] == expected, (name, report["images"], expected))


if __name__ == "__main__":
    a = argparse.ArgumentParser()
    a.add_argument("--wpt", required=True, type=Path)
    a.add_argument("--chromium", type=Path)
    a.add_argument("--native", type=Path)
    opt = a.parse_args()
    require(opt.chromium or opt.native, "provide --chromium and/or --native")
    found, local_images = inventory(opt.wpt)
    if opt.chromium:
        chromium(opt.chromium.resolve(), found, local_images)
    if opt.native:
        native(opt.native.resolve(), found)
    print(json.dumps({"wpt_revision": PIN, "case_files": len(found), "static_observations": sum(len(v[2]) for v in found.values()),
                      "chromium_run": bool(opt.chromium), "native_run": bool(opt.native)}))
