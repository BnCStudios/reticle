#!/usr/bin/env python3
"""Owned screen/feature-query controls, never included in the WPT score."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

from PIL import Image
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
RED = (255, 0, 0)
GREEN = (0, 128, 0)

MEDIA = [
    ("aspect-low", "(aspect-ratio > 1.5)", 100, 100, RED),
    ("aspect-high", "(aspect-ratio > 1.5)", 200, 100, GREEN),
    ("aspect-math", "(aspect-ratio: calc(sign(17px - 1rem) * 4) / calc(1 + 1))", 200, 100, GREEN),
    ("aspect-infinite", "(max-aspect-ratio:0/0)", 200, 100, GREEN),
    ("device-virtual", "(device-aspect-ratio: 2)", 200, 100, GREEN),
    ("absolute-unit", "(min-width: 1in)", 96, 100, GREEN),
    ("absolute-unit-cutoff", "(min-width: 1in)", 95, 100, RED),
    ("length-rounded", "(width: 2.54cm)", 96, 100, GREEN),
    ("scientific-number", "(width:9.6e1px)", 96, 100, GREEN),
    ("typed-math", "(min-width:calc(1rem * 5 + 16px))", 96, 100, GREEN),
    ("typed-math-cutoff", "(min-width:calc(1rem * 5 + 16px))", 95, 100, RED),
    ("resolution", "(resolution:calc(2x - 96dpi))", 200, 100, GREEN),
    ("screen-color", "(color: 8) and (not (monochrome)) and (grid: 0)", 200, 100, GREEN),
    ("wide-gamut-not-selected", "(color-gamut:p3)", 200, 100, RED),
    ("gamut-unknown-remains-unknown", "not (color-gamut:garbage)", 200, 100, RED),
    ("whole-negative-exclusion", "not screen and (orientation:landscape)", 200, 100, RED),
    ("whole-negative-inclusion", "not screen and (orientation:landscape)", 100, 200, GREEN),
    ("nested-short-circuit", "((width > 199px) and (height:100px)) or (orientation:portrait)", 200, 100, GREEN),
    ("invalid-branch-recovery", "not and, screen and (width)", 200, 100, GREEN),
    ("invalid-branch-is-not-inversion", "not only", 200, 100, RED),
    ("missing-condition-is-all", "", 200, 100, GREEN),
]
SUPPORTS = [
    ("supported", "(margin: 0)", GREEN),
    ("negated-supported", "not (margin: 0)", RED),
    ("nested-supported", "((margin: 0) and ((background-color:green)))", GREEN),
    ("or", "(margin: 0) or (unimplemented-example: 2px)", GREEN),
    ("typed-invalid", "not (z-index: 2px)", GREEN),
    ("typed-invalid-and", "(z-index: 2px) and (unimplemented-example: 2px)", RED),
]
REFUSE = [
    ("unsupported-media-dimensions", "@media (min-width:10ch)"),
    ("missing-feature-is-not-negative", "@supports not (unimplemented-example: 2px)"),
    ("unsupported-selector-is-not-negative", "@supports not selector(:has(a))"),
]

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def source(prelude):
    return f'<!doctype html><style>html,body{{margin:0}}div{{width:40px;height:40px;background:red}}{prelude}{{div{{background:green}}}}</style><div></div>'

def native(exe, text, w, h, temp):
    p = subprocess.run([str(exe), "snapshot", "--viewport", str(w), str(h), "--certify-static", "--standards-body-flow", "--recover-static-html"], input=text.encode(), capture_output=True, timeout=10)
    if p.returncode:
        return None, p.returncode, p.stdout.decode(errors="replace"), p.stderr.decode(errors="replace")
    svg = Path(temp) / "scene.svg"
    png = Path(temp) / "scene.png"
    svg.write_text(json.loads(p.stdout)["svg"])
    subprocess.run(["inkscape", str(svg), "--export-filename", str(png)], capture_output=True, check=True, timeout=10)
    with Image.open(png) as im:
        return im.convert("RGB").tobytes(), 0, "", ""

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--renderer", required=True, type=Path)
    parser.add_argument("--chromium", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    a = parser.parse_args()
    assert digest(a.chromium) == PIN
    renderer_pin = digest(a.renderer)
    rows = []
    descriptions = [(name, "@media " + q, w, h, expected) for name,q,w,h,expected in MEDIA]
    descriptions.extend((name, "@supports " + q, 200, 100, expected) for name,q,expected in SUPPORTS)
    with sync_playwright() as pw, tempfile.TemporaryDirectory(prefix="v57-conditional-control-") as temp:
        chrome = pw.chromium.launch(executable_path=str(a.chromium), headless=True, chromium_sandbox=True, args=[
            "--disable-background-networking", "--disable-sync", "--no-first-run", "--host-resolver-rules=MAP * ~NOTFOUND",
        ])
        try:
            for name,prelude,w,h,expected in descriptions:
                text = source(prelude)
                page = chrome.new_page(viewport={"width":w,"height":h}, device_scale_factor=1, java_script_enabled=False, service_workers="block")
                try:
                    page.route("**/*", lambda route: route.abort())
                    page.set_content(text, wait_until="load")
                    img = Path(temp) / "reference.png"
                    page.screenshot(path=img)
                finally:
                    page.close()
                with Image.open(img) as im:
                    reference = im.convert("RGB").tobytes()
                actual, code, _, err = native(a.renderer, text, w, h, temp)
                color_at = (20 * w + 20) * 3
                assert tuple(reference[color_at:color_at+3]) == expected, (name, "reference", tuple(reference[color_at:color_at+3]), expected)
                assert code == 0 and actual is not None, (name, err)
                assert actual == reference, (name, "RGB mismatch", tuple(actual[color_at:color_at+3]), expected)
                rows.append({"name": name, "viewport": [w,h], "expected_rgb": expected, "source_sha256": hashlib.sha256(text.encode()).hexdigest(), "exact_rgb_sha256": hashlib.sha256(actual).hexdigest()})
            refusals = []
            for name,prelude in REFUSE:
                actual, code, out, err = native(a.renderer, source(prelude), 200, 100, temp)
                assert actual is None and code == 1 and not out and ("UnsupportedMedia" in err or "FeatureQueryUnproven" in err), (name, code, out, err)
                refusals.append(name)
        finally:
            chrome.close()
    assert digest(a.renderer) == renderer_pin and digest(a.chromium) == PIN
    a.output.write_text(json.dumps({"native_sha256": renderer_pin, "chromium_sha256": PIN, "matched": rows, "atomic_refusals": refusals, "wpt_credit": 0}, indent=2)+"\n")
    print(len(rows), "exact authored RGB controls;", len(refusals), "atomic refusals")

if __name__ == "__main__":
    main()
