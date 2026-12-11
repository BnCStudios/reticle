"""Owned-fixture native leading margin regression, with optional Chrome oracle."""
import argparse
import hashlib
import itertools
import json
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET

CHROME_158 = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
NS = "{http://www.w3.org/2000/svg}"


def html(position, leading, padding, absolute):
    sibling = '<div class="sr"></div>' if absolute else ""
    return (f'<!doctype html><html><head><style>body{{margin:0}}.one{{height:90px;margin-bottom:24px}}'
            f'.two{{position:{position};padding-top:{padding}px;margin-bottom:40px}}'
            f'.p{{margin-top:{leading}px;height:56px}}.last{{height:1px;background:red}}'
            '.sr{position:absolute;top:0;left:0;height:1px;width:1px;background:blue}'
            f'</style></head><body><div class="one"></div><div class="two">{sibling}'
            '<div class="p"></div></div><div class="last"></div></body></html>')


def snapshot(binary, source):
    return subprocess.run([binary, "snapshot", "--certify-static", "--standards-body-flow",
                           "--viewport", "608", "800"], input=source.encode(), capture_output=True,
                          timeout=15, check=False)


def rect(root, color):
    return [tuple(float(n.attrib[k]) for k in ("x", "y", "width", "height"))
            for n in root.iter(NS + "rect") if n.get("fill") == color]


def require(condition, evidence):
    if not condition:
        raise AssertionError(evidence)


def cases(binary, page=None):
    for position, leading, padding, absolute in itertools.product(("static", "relative"), (0, 24), (0, 1), (False, True)):
        source = html(position, leading, padding, absolute)
        native = snapshot(binary, source)
        if native.returncode != 0:
            raise AssertionError(native.stderr)
        frame = json.loads(native.stdout)
        # Chrome pinned reference: 24px preceding margin and leading margin
        # collapse on the open edge, but do not adjoin through top padding.
        height = 211 + padding + (leading if padding else 0)
        require(frame["body_geometry"] == dict(x=0, y=0, width=608, height=height), frame["body_geometry"])
        root = ET.fromstring(frame["svg"])
        red = rect(root, "#ff0000")
        blue = rect(root, "#0000ff")
        require(red == [(0, height - 1, 608, 1)], red)
        require(blue == ([(0, 114 if position == "relative" else 0, 1, 1)] if absolute else []), blue)
        require(frame["actions"] == [], frame["actions"])
        if page:
            page.set_content(source)
            oracle = page.evaluate("""() => {
                const rect=e=>{const r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height]};
                return [rect(document.body),rect(document.querySelector('.last')),
                        document.querySelector('.sr')&&rect(document.querySelector('.sr'))]
            }""")
            require(oracle == [[0, 0, 608, height], list(red[0]), list(blue[0]) if blue else None], oracle)
    for source in (
        '<!doctype html><style>body{margin:0}section{position:relative;top:2px}p{margin:24px 0 0;height:56px}</style><section><p></p></section>',
        '<!doctype html><style>body{margin:0}section{position:relative}p{margin:24px 0 0;height:56px}</style><section><p></p><p></p></section>',
        '<!doctype html><style>body{margin:0}section{position:relative}p{margin:24px 0 0;height:56px}.a{position:absolute;height:1px;width:1px}</style><section><div class=a></div><p></p></section>',
    ):
        held = snapshot(binary, source)
        require(held.returncode == 1 and not held.stdout and b"UnsupportedNestedFlow" in held.stderr, held.stderr)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("binary", type=Path)
    p.add_argument("--chromium", type=Path)
    a = p.parse_args()
    if a.chromium:
        if hashlib.sha256(a.chromium.read_bytes()).hexdigest() != CHROME_158:
            p.error("Chromium pin mismatch")
        from playwright.sync_api import sync_playwright
        with sync_playwright() as pw:
            browser = pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True)
            page = browser.new_page(offline=True, java_script_enabled=False, viewport={"width": 608, "height": 800})
            page.route("**/*", lambda route: route.abort())
            cases(a.binary, page)
            browser.close()
    else:
        cases(a.binary)
    print("16 native geometry/paint owner cases and 3 zero-output refusals verified")


if __name__ == "__main__":
    main()
