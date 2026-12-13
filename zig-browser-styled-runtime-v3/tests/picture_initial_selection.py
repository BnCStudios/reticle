"""Run static picture selection on exact WPT HTML with no WPT script or network."""
import argparse
from base64 import b64decode
from hashlib import file_digest, sha256
import json
from pathlib import Path
import subprocess

ROOT = Path("html/semantics/embedded-content/the-img-element")
PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
AUTHORED = b"""<!doctype html>
<picture><source type="image/webp" media="(min-width: 800px)" srcset="wide.png 1x, wide-double.png 2x">
         <source type="image/png" media="(max-width: 799px)" sizes="400px" srcset="narrow.png 400w, narrow-double.png 800w">
         <img src="data:,default" sizes="400px"><source srcset="data:,late"></picture>
<picture><source srcset="data:,raw 1w" sizes="0px"><source srcset="data:,later"><img src="data:,f"></picture>
<picture><template><source srcset="data:,hidden"></template><img src="data:,fallback"></picture>
<picture><source srcset="data:,first 1x 1x, data:,second 1x"><img src="data:,fallback"></picture>
<picture><source type="image/unsupported" srcset="data:,unknown"><source media="not all" srcset="data:,silent">
         <source srcset="data:,right"><img></picture>
<picture><source srcset="data:,outer"><div><img src="data:,inner"></div><img src="data:,outer-fallback"></picture>
<picture><source type="image/webp" srcset="data:,no-source-url 0w"><img srcset="narrow-solo.png 100w, wide-solo.png 800w" sizes="100px"></picture>
<picture><source media="(min-resolution: 2dppx)" srcset="retina.png"><img src="basic.png"></picture>
<picture><source srcset="small-src.png 100w, big-src.png 900w"><img sizes="90px" src="basic.png"></picture>"""
CASES = {
    "update-the-source-set.html": ("1ca088cd6ed407bdf9e1e33b80fddced719431adccca6a6c8dc64d7c299bbc0b", None),
    "img-picture-ancestor.html": ("5b189bb04e325e8c111e42c4624bdfec3c6330a8a52293a84ecb13c0f6605806", ["data:,b", "data:,f"]),
    "source-relevant-mutations.html": ("4448d676580c20f71c98246d9e3ab32c3d0fc72a437a196d55f0855337f4e33b", ["data:,s1", "data:,s1"]),
}
AUTHORED_ASSETS = {"narrow.png", "narrow-double.png", "narrow-solo.png",
                   "wide.png", "wide-double.png", "wide-solo.png", "retina.png", "basic.png",
                   "small-src.png", "big-src.png"}
PNG = b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/agkAAAAASUVORK5CYII=")
AUTHORED_VIEWPORTS = ((799, 1), (799, 2), (800, 1), (800, 2))


def sha(data):
    return sha256(data).hexdigest()


def ensure(ok, note):
    if not ok:
        raise ValueError(note)


def inputs(wpt):
    for name, (digest, expects) in CASES.items():
        body = (wpt / ROOT / name).read_bytes()
        ensure(sha(body) == digest, name)
        yield name, body, 800, 1, expects
    for width, dpr in AUTHORED_VIEWPORTS:
        winners = {(799, 1): "narrow.png", (799, 2): "narrow-double.png", (800, 1): "wide.png",
                   (800, 2): "wide-double.png"}
        expects = [winners[width, dpr], "data:,raw", "data:,fallback", "data:,second",
                   "data:,right", "data:,inner", "data:,outer",
                   "wide-solo.png" if dpr == 2 else "narrow-solo.png",
                   "retina.png" if dpr == 2 else "basic.png", "big-src.png"]
        yield f"authored-{width}-{dpr}.html", AUTHORED, width, dpr, expects


def reference(chrome, fixtures):
    from playwright.sync_api import sync_playwright
    with chrome.open("rb") as f:
        ensure(file_digest(f, "sha256").hexdigest() == CHROME, "Chromium digest")
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(chrome), chromium_sandbox=True,
                                     args=["--disable-background-networking"])
        try:
            for name, body, width, dpr, expects in fixtures:
                url = "https://fixtures.invalid/" + ROOT.as_posix() + "/" + name
                unexpected = []
                page = browser.new_page(viewport={"width": width, "height": 600}, device_scale_factor=dpr)
                def route(r):
                    if r.request.url == url and r.request.resource_type == "document":
                        return r.fulfill(status=200, body=body, headers={
                            "Content-Type": "text/html;charset=utf-8",
                            "Content-Security-Policy": "default-src 'none'; img-src data: 'self'",
                        })
                    if name.startswith("authored-") and r.request.resource_type == "image":
                        base = url.rsplit("/", 1)[0] + "/"
                        if r.request.url.startswith(base) and r.request.url[len(base):] in AUTHORED_ASSETS:
                            return r.fulfill(status=200, body=PNG, headers={"Content-Type": "image/png",
                                                                            "Cache-Control": "no-store"})
                    unexpected.append(r.request.url)
                    return r.abort()
                try:
                    page.route("**/*", route)
                    page.goto(url, wait_until="load", timeout=12000)
                    rows = page.evaluate("""() => Array.from(document.images, img => {
                      const p = img.parentElement;
                      let source = null;
                      // Structural evidence only: the first source element is
                      // not necessarily the candidate ultimately selected.
                      if (p?.localName === 'picture') {
                        source = Array.from(p.children).findIndex(n => n === img);
                      }
                      return {selected: img.currentSrc, id: img.id, parent: p?.localName,
                              expected: img.getAttribute('data-expect'), preceding: source};
                    })""")
                    ensure(not unexpected and len(rows) != 0, (name, unexpected))
                    if name.startswith("authored-"):
                        base = url.rsplit("/", 1)[0] + "/"
                        for row in rows:
                            row["selected"] = row["selected"].removeprefix(base)
                    if expects is not None:
                        ensure([x["selected"] for x in rows] == expects, (name, rows, expects))
                    else:
                        ensure(sum(x["expected"] is not None for x in rows) == 89, len(rows))
                    yield name, {"sha256": sha(body), "rows": rows}
                finally:
                    page.close()
        finally:
            browser.close()


def native(exe, oracle, fixtures):
    ensure(oracle["revision"] == PIN and oracle["chrome_sha256"] == CHROME, "oracle pins")
    for name, body, width, dpr, _ in fixtures:
        expected = oracle["cases"][name]
        ensure(expected["sha256"] == sha(body), ("source digest", name))
        p = subprocess.run([exe, "inspect-image-sources", str(width), str(dpr)],
                           input=body, capture_output=True, timeout=12)
        ensure(p.returncode == 0 and not p.stderr, (name, p.returncode, p.stderr[:320]))
        got = json.loads(p.stdout)
        raw = got["images"]
        ensure(got["source_sha256"] == sha(body) and len(raw) == len(expected["rows"]), (name, "shape"))
        mismatches = [(i, a, b) for i, (a, b) in enumerate(zip(raw, expected["rows"])) if a["selected"] != b["selected"]]
        ensure(not mismatches, (name, mismatches))
        if name.startswith("authored-"):
            chosen = [a["picture_source"] is not None for a in raw]
            ensure(chosen == [True, True, False, True, True, False, True, False, dpr == 2, True],
                   (name, "direct source provenance", chosen))
            ensure(all(r["picture_source"] is None or r["picture_source"] < r["row"] for r in raw),
                   (name, "source precedes selected image"))
        mutated = body.replace(b"data-expect", b"data-unused")
        if mutated != body:
            p = subprocess.run([exe, "inspect-image-sources", str(width), str(dpr)], input=mutated,
                               capture_output=True, timeout=12, check=True)
            ensure(json.loads(p.stdout)["images"] == raw, (name, "answer independence"))
        yield name, {"rows": len(raw),
                     "direct_picture_source_winners": sum(row["picture_source"] is not None for row in raw),
                     "original_wpt_expectations": sum(t["expected"] is not None for t in expected["rows"]),
                     "original_wpt_vs_chromium_disagreements": [i for i, t in enumerate(expected["rows"])
                         if t["expected"] is not None and t["selected"] != t["expected"]]}


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--wpt", type=Path, required=True)
    p.add_argument("--oracle", type=Path, required=True)
    p.add_argument("--chromium", type=Path)
    p.add_argument("--native", type=Path)
    args = p.parse_args()
    fixtures = list(inputs(args.wpt))
    if args.chromium:
        rows = dict(reference(args.chromium.resolve(), fixtures))
        args.oracle.write_text(json.dumps({"revision": PIN, "chrome_sha256": CHROME, "cases": rows}, indent=2) + "\n")
        print({k: len(v["rows"]) for k, v in rows.items()})
    if args.native:
        output = dict(native(args.native.resolve(), json.loads(args.oracle.read_text()), fixtures))
        print(json.dumps(output, indent=2))
    if not (args.chromium or args.native):
        p.error("provide --chromium and/or --native")
