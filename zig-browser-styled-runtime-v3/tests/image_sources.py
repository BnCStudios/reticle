"""Check inert browser image-source selection. No served assets, WPT JS or network."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
DIR = Path("html/semantics/embedded-content/the-img-element/srcset")
CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
CASES = {
    "parse-a-srcset-attribute.html": ("b1dae4f861299a921c7cf7f67101bbd268dedc03281e51db1716bb84511fd6c4", 236),
    "select-an-image-source.html": ("b3a28658ff9afc2e6fec22dcc28cbba24312e5c123f5c09e59f8540e3adcc80b", 13),
}
BASE = "https://fixtures.invalid/" + DIR.as_posix() + "/"
AUTHORED = b"""<!doctype html>
<img src="data:,default" srcset="data:,large 2x">
<template><img src="data:,not-connected"></template>
<img src="data:,low" srcset="data:,one 1x, data:,same 1x">
<img src="data:,ignored" srcset="data:,large 1600w, data:,small 800w">
<img srcset="data:,invalid 0w, data:,good 1w 1h">
<img srcset="data:,invalid 1x 1x" src="data:,fallback">
<img srcset="data:,a&amp;b" data-expect="not-used">
<img srcset="data:,small 400w, data:,big 800w" sizes="(min-width: 801px) 800px, 400px">
<img srcset="data:,bad (, data:,inner 1x, ), data:,tail 1e0x">
<img srcset="data:,first 1x" SRCSET="data:,last 1x">
<img src="data:,solo">
<img>
"""
EXPECTED = ["data:,default", "data:,one", "data:,small", "data:,good", "data:,fallback",
            "data:,a&b", "data:,small", "data:,tail", "data:,first", "data:,solo", ""]


def ensure(condition, detail):
    if not condition:
        raise ValueError(detail)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def inputs(root):
    for name, (digest, count) in CASES.items():
        body = (root / DIR / name).read_bytes()
        ensure(sha(body) == digest, (PIN, name, "input digest"))
        yield name, body, count


def reference(chrome, cases):
    from playwright.sync_api import sync_playwright
    with chrome.open("rb") as file:
        ensure(hashlib.file_digest(file, "sha256").hexdigest() == CHROME, "pinned Chromium required")
    result = {}
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=str(chrome), chromium_sandbox=True,
                                    args=["--disable-background-networking"])
        try:
            for name, body, count in cases:
                url = BASE + name
                page = browser.new_page(viewport={"width": 800, "height": 600}, device_scale_factor=1)
                unexpected = []

                def handle(route):
                    request = route.request
                    if request.url == url and request.resource_type == "document":
                        return route.fulfill(status=200, body=body, headers={
                            "Content-Type": "text/html;charset=utf-8",
                            "Content-Security-Policy": "default-src 'none'; img-src data: 'self'",
                        })
                    # The leading NBSP case resolves to this non-existent relative resource.
                    if request.resource_type == "image" and request.url == BASE + "%C2%A0data:,a":
                        return route.fulfill(status=404, body=b"")
                    unexpected.append(request.url)
                    return route.abort()

                try:
                    page.route("**/*", handle)
                    page.goto(url, wait_until="load", timeout=12000)
                    rows = page.evaluate("""() => Array.from(document.images, image => {
                      const raw = image.getAttribute('data-expect');
                      const resolve = image.hasAttribute('data-resolve');
                      return { raw, resolve, srcset: image.getAttribute('srcset'),
                               expected: resolve ? new URL(raw, location.href).href : raw,
                               current: image.currentSrc };
                    })""")
                    ensure(not unexpected and len(rows) == count, (name, unexpected, len(rows), count))
                    for index, row in enumerate(rows):
                        ensure(row["raw"] is not None, (name, index, "missing expectation"))
                        ensure(row["current"] == row["expected"], (name, index, row))
                    result[name] = {"sha256": sha(body), "rows": rows}
                finally:
                    page.close()
        finally:
            browser.close()
    return {"revision": PIN, "chrome_sha256": CHROME, "cases": result}


def invoke(exe, body, width=800, dpr="1", error=None):
    with tempfile.TemporaryDirectory(prefix="inspect-img-") as scratch:
        child = subprocess.run([exe, "inspect-image-sources", str(width), dpr],
                               input=body, timeout=12, capture_output=True, cwd=scratch,
                               env={"PATH": "/usr/bin:/bin", "HOME": scratch, "LANG": "C.UTF-8"})
    if error:
        ensure(child.returncode == 1 and not child.stdout and
               child.stderr == f"zig-styled-browser: {error}\n".encode(),
               (child.returncode, child.stderr[:200], len(child.stdout)))
        return
    ensure(child.returncode == 0 and not child.stderr, (child.returncode, child.stderr[:200]))
    out = json.loads(child.stdout)
    ensure(out["schema"] == "zig-image-sources/1" and out["source_sha256"] == sha(body)
           and out["viewport"] == width and out["dpr"] == float(dpr), "receipt")
    rows = out["images"]
    ensure(all(a["row"] < b["row"] for a, b in zip(rows, rows[1:])), "image order")
    return rows


def check(exe, oracle, cases):
    ensure(oracle["revision"] == PIN and oracle["chrome_sha256"] == CHROME, "oracle pin")
    out = {}
    for name, body, count in cases:
        reference_case = oracle["cases"][name]
        ensure(reference_case["sha256"] == sha(body), "oracle fixture hash")
        expected = reference_case["rows"]
        native = invoke(exe, body)
        ensure(len(native) == len(expected) == count, (name, len(native)))
        for index, (a, b) in enumerate(zip(native, expected)):
            ensure(a["selected"] == b["raw"] and b["current"] == b["expected"] and
                   a["srcset"] == b["srcset"], (name, index, a, b))
        # A second, uncredited metamorphic control: no answer keys or titles
        # can influence source selection in the native image discovery path.
        clean = body.replace(b"data-expect", b"data-unused").replace(b"data-resolve", b"data-ignored")
        ensure(clean != body and invoke(exe, clean) == native, (name, "answer independence"))
        out[name] = {"sha256": sha(body), "ordered_candidate_matches": count,
                     "requires_separate_url_resolution": sum(r["resolve"] for r in expected),
                     "selected_nonempty": sum(bool(r["selected"]) for r in native),
                     "selection_sha256": sha(json.dumps(native, sort_keys=True).encode())}

    def urls(source, width=800, dpr="1"):
        return [r["selected"] for r in invoke(exe, source, width, dpr)]

    ensure(urls(AUTHORED) == EXPECTED, "authored fallback and tokenizer")
    ensure(urls(AUTHORED, 801)[6] == "data:,big", "responsive source size")
    ensure(urls(AUTHORED, 800, "2")[0] == "data:,large", "dynamic density")
    for source, width, dpr, reason in [
        (b"<picture><source srcset='a 1w' sizes='auto'><img src='b'></picture>", 800, "1", "UnsupportedResponsiveImage"),
        (b"<img srcset='a 2w' sizes='auto'>", 800, "1", "UnsupportedResponsiveImage"),
        (b"<img srcset='" + b"a," * 1100 + b"'>", 800, "1", "SourceSetLimit"),
        (b"<img srcset='" + b"a 1x, " * 17 + b"'>", 800, "1", "SourceSetLimit"),
        (b"\xff", 800, "1", "InvalidUtf8"),
        (b"X" * 65537, 800, "1", "InputTooLarge"),
        (b"", 0, "1", "InvalidImageSourceOptions"),
        (b"", 800, "NaN", "InvalidImageSourceOptions"),
    ]:
        invoke(exe, source, width, dpr, error=reason)
    return {"revision": PIN, "scope": "Static HTML source selection before URL resolution, no WPT script, image fetch, decode or layout. Not tree, CSS, JS or complete WPT credit.",
            "renderer_sha256": sha(exe.read_bytes()), "chrome_sha256": CHROME, "cases": out,
            "authored_runs": 3, "atomic_refusals": 8}


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--wpt", type=Path, required=True)
    p.add_argument("--oracle", type=Path, required=True)
    p.add_argument("--chromium", type=Path)
    p.add_argument("--native", type=Path)
    args = p.parse_args()
    fixtures = list(inputs(args.wpt))
    if args.chromium:
        doc = reference(args.chromium.resolve(), fixtures)
        args.oracle.write_text(json.dumps(doc, indent=2) + "\n")
        print(json.dumps({name: len(data["rows"]) for name, data in doc["cases"].items()}))
    if args.native:
        print(json.dumps(check(args.native.resolve(), json.loads(args.oracle.read_text()), fixtures), indent=2))
    if not (args.chromium or args.native):
        p.error("provide --chromium and/or --native")
