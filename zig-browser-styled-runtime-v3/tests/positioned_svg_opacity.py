"""Product CLI regression. Optional: python3 tests/positioned_svg_opacity.py BIN --chromium SHELL.

Chromium rasterizes both the authored HTML and the product SVG, not the JSON envelope.
The refusals bound native certification today, not what browsers should eventually support.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
import xml.etree.ElementTree as ET

NS = "{http://www.w3.org/2000/svg}"
SHELL_158 = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"


def document(case):
    before = case == "b"
    top = 23 if case == "overlap" else 3
    paint = "#1166bb;opacity:.25" if before else "#c81428;opacity:.5"
    if case == "effect":
        paint += ";box-shadow:0 0 2px black"
    owner = ("<div id=owner><svg id=ornament width=5 height=5 viewBox='0 0 5 5'>"
             "<path d='M0 0h5v5h-5z'/></svg></div>")
    aside = "<aside><span></span></aside>" if case == "nested" else "<aside></aside>"
    body = aside + owner if before else owner + aside
    if case == "extra":
        body += '<main style="width:1px;height:1px;background:red"></main>'
    return ("<!doctype html><html><head><style>html,body{margin:0;background:white}"
            f"#owner{{position:relative;left:{15 if before else 10}px;top:0;width:40px;height:24px}}"
            f"#ornament{{position:absolute;display:block;left:4px;top:{top}px;fill:black}}"
            f"aside{{width:16px;height:8px;background:{paint}}}"
            f"</style></head><body>{body}</body></html>").encode()


def snapshot(source):
    return subprocess.run([args.binary, "snapshot", "--certify-static", "--fixed-first-frame",
                           "--standards-body-flow", "--viewport", "128", "80"],
                          input=source, capture_output=True, timeout=15)


def screenshot(data, extension):
    with TemporaryDirectory() as tmp:
        page = Path(tmp).resolve() / ("page." + extension)
        page.write_bytes(data)
        png = page.with_suffix(".png")
        subprocess.run([args.chromium, "--headless", "--disable-background-networking", "--disable-sync",
                        "--no-first-run", "--window-size=128,80", f"--user-data-dir={page.parent / 'profile'}",
                        f"--screenshot={png}", page.as_uri()], capture_output=True, check=True, timeout=20)
        return png.read_bytes()


def bounds(node):
    return tuple(float(node.attrib[key]) for key in ("x", "y", "width", "height"))


class PositionedSvgOpacity(unittest.TestCase):
    def test_disjoint_siblings(self):
        frames = set()
        for case, x, y, aside_y, alpha, color in [
            ("a", 14, 3, 24, .5, "#c81428"),
            ("b", 19, 11, 0, .25, "#1166bb"),
        ]:
            with self.subTest(case=case):
                source = document(case)
                result = snapshot(source)
                self.assertEqual(result.returncode, 0, result.stderr)
                frame = json.loads(result.stdout)
                self.assertEqual(frame["certificate"]["document_sha256"], hashlib.sha256(source).hexdigest())
                self.assertEqual(frame["viewport"], {"width": 128, "height": 80})
                self.assertEqual(frame["actions"], [])
                svg = ET.fromstring(frame["svg"])
                layer, = svg.findall(f".//{NS}g[@data-kind='isolated-opacity']")
                icon, = svg.findall(f".//{NS}svg[@data-kind='svg-path-viewport']")
                self.assertTrue(any(layer in parent and icon in parent for parent in svg.iter()),
                                "opacity must not be applied to the SVG")
                rect, = layer
                self.assertEqual(rect.tag, NS + "rect")
                self.assertEqual(bounds(rect), (0, aside_y, 16, 8))
                self.assertEqual(rect.attrib["fill"], color)
                self.assertEqual(float(layer.attrib["opacity"]), alpha)
                self.assertEqual(bounds(icon), (x, y, 5, 5))
                path, = icon
                self.assertEqual(path.tag, NS + "path")
                self.assertEqual(path.attrib["d"], "M0 0h5v5h-5z")
                self.assertEqual(path.attrib["fill"], "#000000")
                if args.chromium:
                    reference = screenshot(source, "html")
                    self.assertEqual(reference, screenshot(frame["svg"].encode(), "svg"))
                    frames.add(reference)
        if args.chromium:
            self.assertEqual(len(frames), 2, "Chromium reference frames must be distinct")

    def test_atomic_refusals(self):
        for case in ("overlap", "nested", "effect", "extra"):
            with self.subTest(case=case):
                result = snapshot(document(case))
                reason = "UnsupportedExteriorShadowScope" if case == "effect" else "UnsupportedPositionScope"
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertEqual(result.stdout, b"")
                self.assertEqual(result.stderr.splitlines()[-1], f"zig-styled-browser: {reason}".encode())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("--chromium", type=Path)
    args = parser.parse_args()
    args.binary = args.binary.resolve(strict=True)
    if args.chromium:
        args.chromium = args.chromium.resolve(strict=True)
        if hashlib.sha256(args.chromium.read_bytes()).hexdigest() != SHELL_158:
            parser.error("expected pinned Linux Chrome Headless Shell 158.0.8127.107")
    unittest.main(argv=[__file__])
