#!/usr/bin/env python3
"""Compare fractional content-box and action geometry through the native CLI."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import subprocess
import tempfile

from PIL import Image
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
BASE = ["snapshot", "--certify-static", "--fixed-first-frame", "--standards-body-flow", "--viewport", "400", "160"]
FLAG = "--container-first-frame"
PATH = "https://fixture.invalid/"
CHILD = '<button class="target" type="button" aria-label="Target"></button>'
SIBLING = '<button class="after" type="button" aria-label="After"></button>'


def sha(blob):
    return hashlib.sha256(blob).hexdigest()


def run(binary, doc, opt_in=True):
    return subprocess.run([str(binary), *BASE, *([FLAG] if opt_in else [])], input=doc,
                          capture_output=True, timeout=20)


def page(width, padded, extra="", child=CHILD, query="(width >= 100.25px)", control=""):
    box = "padding:0 4px;border:2px solid black;" if padded else ""
    css = (
        "body{margin:0;background:white}"
        ".pane{display:block;container-type:inline-size;"
        f"width:{width};height:55px;box-sizing:border-box;background:yellow;{box}}}"
        "button{display:block;appearance:none;box-sizing:border-box;padding:0;margin:0;border:none;width:30px;height:20px;background:red}"
        f"@container {query}{{.target{{width:55px;background:lime}}}}"
        ".after{background:blue}"
        + extra + control
    )
    doc = f'<!doctype html><html><head><style>{css}</style></head><body><div class="pane">{child}</div>{SIBLING}</body></html>'
    return doc.encode(), css.encode()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("chromium", "baseline", "candidate", "out"):
        parser.add_argument("--" + key, required=True, type=Path)
    a = parser.parse_args()
    chrome = a.chromium.resolve()
    assert sha(chrome.read_bytes()) == PIN
    cases = [
        ("px-below", page("100.1875px", False), 6412, False),
        ("px-equal", page("100.25px", False), 6416, True),
        ("px-above", page("100.34375px", False), 6422, True),
        ("padded-below", page("112.1875px", True), 6412, False),
        ("padded-equal", page("112.25px", True), 6416, True),
        ("padded-above", page("112.34375px", True), 6422, True),
        ("body-percent-below", page("25.046875%", False), 6412, False),
        ("body-percent-above", page("25.0859375%", False), 6422, True),
        ("padded-body-percent-below", page("28.046875%", True), 6412, False),
        ("padded-body-percent-above", page("28.0859375%", True), 6422, True),
        ("nonviewport-percent-basis", page("50.171875%", False, "body{width:200px}"), 6422, True),
    ]
    # Earliest important layer beats a later important layer only while
    # its own fractional query is true. The ordinary unlayered rule still
    # participates in proof counts but cannot win the important cascade.
    layered = (
        "@layer first,last;"
        "@layer first{@container (width >= 100.25px){.target{width:57px!important;background:lime!important}}}"
        "@layer last{.target{width:34px!important;background:red!important}}"
    )
    cases.extend([
        ("important-layer-below", page("112.1875px", True, layered), 6412, False),
        ("important-layer-above", page("112.34375px", True, layered), 6422, True),
    ])
    failures = {
        "nested-percent": page("100.34375px", False, ".target{width:50%}"),
        "nested-fractional": page("100.34375px", False, ".target{width:50.5px}"),
        "child-auto-margin": page("100.34375px", False, ".target{margin-left:auto}"),
        "named-query": page("100.34375px", False, query="route (width >= 100.25px)"),
        "height-query": page("100.34375px", False, query="(height >= 20px)"),
        "deep-child": page("100.34375px", False, child="<div>" + CHILD + "</div>"),
        "nested-button-form-type": page("100.34375px", False, child=CHILD.replace('type="button"', 'type="submit"')),
        "nested-button-text": page("100.34375px", False, child=CHILD.replace('></button>', '>Hi</button>')),
        "nested-button-autofocus": page("100.34375px", False, child=CHILD.replace('></button>', ' autofocus></button>')),
        "fractional-min": page("100.34375px", False, ".pane{min-width:80.5px}"),
        "host-auto-margin": page("100.34375px", False, ".pane{margin-left:auto}"),
    }
    summary = {"chromium_sha256": PIN, "native_sha256": sha(a.candidate.read_bytes()),
               "baseline_sha256": sha(a.baseline.read_bytes()), "positive": {}, "negative": {}}
    with tempfile.TemporaryDirectory() as t, sync_playwright() as driver:
        tmp = Path(t)
        b = driver.chromium.launch(executable_path=str(chrome), chromium_sandbox=True,
                                   args=["--disable-background-networking", "--host-resolver-rules=MAP * ~NOTFOUND"])
        for label, (doc, css), expected_px64, match in cases:
            old, no_flag, native = run(a.baseline, doc), run(a.candidate, doc, False), run(a.candidate, doc)
            assert old.returncode == native.returncode == 0 and old.stdout == native.stdout, label
            assert no_flag.returncode and not no_flag.stdout, label
            assert native.returncode == 0, (label, native.stderr)
            c = b.new_context(viewport={"width":400, "height":160}, device_scale_factor=1, offline=True,
                              java_script_enabled=False, service_workers="block")
            c.route("**/*", lambda r: r.fulfill(status=200, body=doc, content_type="text/html") if r.request.url == PATH else r.abort())
            p = c.new_page()
            assert p.goto(PATH).ok
            ref = p.evaluate("""() => {
                const h = document.querySelector('.pane'), t = h.firstElementChild;
                const box = h.getBoundingClientRect(), style = getComputedStyle(h);
                const edge = k => parseFloat(style[k]);
                const content = box.width - edge('borderLeftWidth') - edge('borderRightWidth') - edge('paddingLeft') - edge('paddingRight');
                const boxOf = e => {const r=e.getBoundingClientRect(); return {x:r.x,y:r.y,width:r.width,height:r.height}};
                const rects = [t, document.querySelector('.after')].map(boxOf);
                const hit = (x,y) => document.elementFromPoint(x,y)?.className || null;
                return {contentPx64: content*64, hostBorderPx64:box.width*64, rects, hits:[hit(rects[0].x+40,rects[0].y+10),hit(10,rects[1].y+10)]};
            }""")
            image = Image.open(io.BytesIO(p.screenshot())).convert("RGB")
            c.close()
            n = json.loads(native.stdout)
            cert = n["certificate"]["container_frame"]
            assert n["generation"] == cert["generation"] == 1
            assert n["certificate"]["source_sha256"] == sha(css)
            assert cert["used_inline_px64"] == ref["contentPx64"] == expected_px64, (label, cert, ref)
            guards = 2 if label.startswith("important-layer-") else 1
            assert (cert["applied"], cert["not_matched"]) == (guards * int(match), guards * int(not match)), (label, cert)
            if guards == 2:
                assert ref["rects"][0]["width"] == (57 if match else 34), (label, ref)
            assert [v["rect"] for v in n["actions"]] == ref["rects"], (label, n["actions"], ref)
            rect = n["actions"][0]["rect"]
            assert ref["hits"] == (["target" if rect["width"] > 40 else "pane", "after"]), (label, ref)
            svg = tmp / "zig.svg"
            svg.write_text(n["svg"])
            png = tmp / "zig.png"
            subprocess.run(["inkscape", str(svg), "--export-filename=" + str(png)], check=True, capture_output=True, timeout=20)
            ours = Image.open(png).convert("RGB")
            assert ours.tobytes() == image.tobytes(), (label, sha(ours.tobytes()), sha(image.tobytes()))
            summary["positive"][label] = {"html_sha256": sha(doc), "source_sha256": sha(css), "rgb_sha256": sha(ours.tobytes()),
                                          "chromium": ref, "native_actions": n["actions"], "receipt": cert}
        b.close()
    for label, (doc, _) in failures.items():
        n = run(a.candidate, doc)
        assert n.returncode and not n.stdout, (label, n.returncode, n.stderr)
        summary["negative"][label] = n.stderr.decode().splitlines()[0]
    a.out.write_text(json.dumps(summary, sort_keys=True, indent=2) + "\n")


if __name__ == "__main__":
    main()
