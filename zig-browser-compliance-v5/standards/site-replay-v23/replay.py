#!/usr/bin/env python3
"""Re-test the exact ten v17 public captures without network or substitution."""
import argparse
from collections import Counter
import hashlib
from io import BytesIO
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
from xml.etree import ElementTree as ET

from PIL import Image

ORIGINAL = Path(__file__).resolve().parent.parent / "site-comparison-v17"
MANIFEST_SHA = "70e40cd70ce9af4b8ed7c50723fe0709289f7a120a54b158f4d8396aa061ed01"
REFERENCE_SHA = {
    "mozilla.png": "28fa8afdcae02955fce22515b75a812e4eaf3780c820b70943692695dba64fc9",
    "react.png": "553a2a304df84aed43a96bd66c92bbe03bc15716c1a65a56f3d18bb39996291f",
    "mdn.png": "65df661d4f5d09461ed8d9cebc48e9baadcf11bf53f9dde6deae6c32f3bca2c2",
    "github.png": "a084ab7a32f75da2173818f597c2c8994d71e8572a0a520612350030c1902501",
    "tailwind-css.png": "a18f77e0d7d1c4a920d347daf95c30bd5f6124972d7efc2968970ba77c401cd2",
    "bootstrap-dashboard.png": "52d940a3e372bf5676ae4a0566d2d1efbdfda5274303a19e8f7e68447f116f7f",
    "three-js-webgl-demo.png": "fce2026b56bec4e208455f7d7eaeecd866bc4ed8d1e30a088f5d58767a3b6580",
    "openstreetmap.png": "f69667e143d0852b7222fe8c8b1bb96d74543c0166a3026a5f2abb673087b52d",
    "web-dev.png": "7bfb79bde7f7958a0a6385f02bc5efe262b4a0c7268610ecdfe0b5d656b0bb64",
    "vercel.png": "82a599f5ed72dd6096f3f216f499192bfefc26061b10de17fc19dfb3454e7be9",
}
VIEWPORT = (1280, 800)
MODES = {"desktop": ["snapshot", "--viewport", "1280", "800"],
         "scripted": ["snapshot", "--scripted"]}
NS = "{http://www.w3.org/2000/svg}"
ELEMENTS = {"svg", "rect", "defs", "g", "clipPath", "path", "use", "linearGradient",
            "radialGradient", "stop", "line", "circle", "ellipse", "polygon", "polyline", "text", "filter", "feGaussianBlur", "mask", "pattern"}
ALLOWED_ATTRS = {
    "id", "xmlns", "width", "height", "viewbox", "x", "y", "x1", "y1", "x2", "y2",
    "dx", "dy", "rx", "ry", "r", "cx", "cy", "d", "points", "transform", "fill", "fill-opacity",
    "fill-rule", "opacity", "stroke", "stroke-width", "stroke-opacity", "stroke-linecap",
    "stroke-linejoin", "offset", "stop-color", "stop-opacity", "gradientunits",
    "gradienttransform", "patternunits", "patterncontentunits", "filterunits", "maskunits",
    "clippathunits", "clip-path", "filter", "mask", "stddeviation", "font-size",
    "font-family", "font-weight", "text-anchor", "data-kind", "preserveaspectratio",
}
INTERNAL = re.compile(r"#[A-Za-z_][A-Za-z0-9_.:-]*\Z")
INTERNAL_URL = re.compile(r"url\(#[A-Za-z_][A-Za-z0-9_.:-]*\)\Z")
ERROR_TAG = re.compile(rb"^zig-styled-browser:\s*([A-Za-z0-9_]+)", re.M)
MAX_SNAPSHOT = 12_000_000
MAX_SVG = 8_000_000


def sha(blob):
    return hashlib.sha256(blob).hexdigest()


def png_size(data):
    with Image.open(BytesIO(data)) as image:
        if image.format != "PNG" or image.width > 4096 or image.height > 4096:
            raise ValueError("InvalidPng")
        image.verify()
    with Image.open(BytesIO(data)) as image:
        rgb = image.convert("RGB")
        if not any(lo != hi for lo, hi in rgb.getextrema()):
            raise ValueError("FlatRaster")
        return image.size


def load_original(folder):
    manifest = (folder / "observations.json").read_bytes()
    if sha(manifest) != MANIFEST_SHA:
        raise ValueError("OriginalManifestHashMismatch")
    prior = json.loads(manifest)
    rows = prior["results"]
    if len(rows) != 10 or [r["chromium_png"] for r in rows] != list(REFERENCE_SHA):
        raise ValueError("OriginalSiteSetMismatch")
    out = []
    for row in rows:
        name = row["chromium_png"]
        if row["status"] != "captured":
            raise ValueError("OriginalCaptureNotAvailable")
        data = (folder / "working-inputs" / Path(name).with_suffix(".html")).read_bytes()
        if len(data) != row["main_html_bytes"] or sha(data) != row["main_html_sha256"]:
            raise ValueError("OriginalHtmlMismatch:" + name)
        reference = (folder / "chromium" / name).read_bytes()
        if sha(reference) != REFERENCE_SHA[name] or png_size(reference) != VIEWPORT:
            raise ValueError("OriginalReferenceMismatch:" + name)
        out.append((row, data))
    return prior, out


def bounded_process(cmd, *, env, cwd, timeout, data=None):
    with tempfile.TemporaryFile() as stdout, tempfile.TemporaryFile() as stderr:
        result = subprocess.run(cmd, input=data, stdin=None if data is not None else subprocess.DEVNULL,
                                cwd=cwd, env=env, stdout=stdout, stderr=stderr, timeout=timeout)
        stdout.seek(0)
        stderr.seek(0)
        return result.returncode, stdout.read(MAX_SNAPSHOT + 1), stderr.read(8192)


def verify_svg(svg, expected):
    if not isinstance(svg, str) or len(svg) > MAX_SVG or "<!" in svg or "<?" in svg:
        raise ValueError("UnsafeOrOversizedSvg")
    root = ET.fromstring(svg)
    if root.tag != NS + "svg" or (int(root.attrib["width"]), int(root.attrib["height"])) != expected:
        raise ValueError("SvgViewportMismatch")
    count = 0
    for node in root.iter():
        if not isinstance(node.tag, str) or not node.tag.startswith(NS) or node.tag[len(NS):] not in ELEMENTS:
            raise ValueError("UnsupportedSvgElement")
        count += 1
        for key, value in node.attrib.items():
            local = key.rsplit("}", 1)[-1].lower()
            if local == "href":
                if key not in ("href", "{http://www.w3.org/1999/xlink}href") or not INTERNAL.fullmatch(value):
                    raise ValueError("ExternalSvgHref")
                continue
            if key.startswith("{") or local not in ALLOWED_ATTRS:
                raise ValueError("UnsupportedSvgAttribute")
            if re.search(r"url\s*\(", value, re.I) and not INTERNAL_URL.fullmatch(value):
                raise ValueError("ExternalSvgReference")
    return count


def attempt(executable, renderer, input_bytes, out, mode, timeout):
    with tempfile.TemporaryDirectory(prefix="zig-site-replay-") as tmp:
        cwd = Path(tmp)
        env = {"PATH": "/usr/bin:/bin", "HOME": tmp, "LANG": "C.UTF-8", "LC_ALL": "C.UTF-8"}
        try:
            code, stdout, stderr = bounded_process([executable, *MODES[mode]], data=input_bytes,
                                                   env=env, cwd=cwd, timeout=timeout)
        except subprocess.TimeoutExpired:
            return {"status": "error", "reason": "NativeTimeout"}
        if code:
            tag = ERROR_TAG.search(stderr)
            return {"status": "rejected" if tag else "error",
                    "reason": tag[1].decode() if tag else "NativeProcessExit",
                    "exit": code}
        try:
            if not stdout or len(stdout) > MAX_SNAPSHOT:
                raise ValueError("MissingOrOversizedSnapshot")
            snapshot = json.loads(stdout)
            viewport = snapshot["viewport"]
            dims = (viewport["width"], viewport["height"])
            if any(type(value) is not int or not 1 <= value <= 4096 for value in dims):
                raise ValueError("InvalidSnapshotViewport")
            if mode == "desktop" and dims != VIEWPORT:
                raise ValueError("DesktopViewportMismatch")
            svg = snapshot["svg"]
            svg_count = verify_svg(svg, dims)
            svg_path = cwd / "native.svg"
            png_path = cwd / "native.png"
            svg_path.write_text(svg, encoding="utf-8")
            raster_code, _, _ = bounded_process(
                [renderer, str(svg_path), "--batch-process", "--export-area-page", "--export-type=png",
                 f"--export-width={dims[0]}", f"--export-height={dims[1]}", f"--export-filename={png_path}"],
                env=env, cwd=cwd, timeout=timeout,
            )
            if raster_code or not png_path.exists():
                raise ValueError("SvgRasterizationFailed")
            raster = png_path.read_bytes()
            if png_size(raster) != dims:
                raise ValueError("RasterViewportMismatch")
            action_count = len(snapshot.get("actions", []))
        except subprocess.TimeoutExpired:
            return {"status": "error", "reason": "RasterTimeout"}
        except (ET.ParseError, json.JSONDecodeError, KeyError, TypeError, OSError) as exc:
            return {"status": "error", "reason": type(exc).__name__}
        except ValueError as exc:
            message = str(exc)
            return {"status": "error", "reason": message if re.fullmatch(r"[A-Za-z]+", message) else "InvalidSnapshot"}
        out.write_bytes(raster)
        return {"status": "rendered", "png": out.name, "sha256": sha(raster),
                "viewport": list(dims), "svg_elements": svg_count, "action_count": action_count}


def replay(prior, fixtures, executable, renderer, out, modes, timeout):
    out.mkdir(parents=True, exist_ok=False)
    pictures = out / "zig-pictures"
    pictures.mkdir()
    report = {
        "schema": 1,
        "provenance": "Exact pinned top-level bytes and original Chromium reference pictures; no live load, resource replay or substitutions.",
        "original_observations_sha256": MANIFEST_SHA,
        "zig_executable_sha256": sha(executable.read_bytes()),
        "chromium_reference": prior["browser"],
        "desktop_viewport": list(VIEWPORT),
        "scripted_note": "Fixed smaller Zig viewport; diagnostic only, not a paired visual comparison.",
        "results": [],
    }
    for original, body in fixtures:
        name = original["chromium_png"]
        row = {k: original[k] for k in ("name", "url", "final_url", "main_html_bytes", "main_html_sha256")}
        row["chromium_reference_sha256"] = REFERENCE_SHA[name]
        for mode in modes:
            output_name = name if mode == "desktop" else f"{Path(name).stem}-{mode}.png"
            row[mode] = attempt(executable, renderer, body, pictures / output_name, mode, timeout)
        report["results"].append(row)
    report["counts"] = {mode: dict(Counter(row[mode]["status"] for row in report["results"]))
                        for mode in modes}
    (out / "observations.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return report["counts"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--original", type=Path, default=ORIGINAL)
    parser.add_argument("--verify-only", action="store_true")
    parser.add_argument("--zig", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--desktop-only", action="store_true")
    parser.add_argument("--timeout", type=int, default=20)
    parser.add_argument("--renderer", type=Path, default=Path("/usr/bin/inkscape"))
    args = parser.parse_args()
    if not args.verify_only and (args.zig is None or args.out is None):
        parser.error("--zig and --out are required unless using --verify-only")
    if not 1 <= args.timeout <= 120:
        parser.error("--timeout must be 1–120")
    prior, fixtures = load_original(args.original.resolve())
    if args.verify_only:
        print(json.dumps({"verified_original_html": len(fixtures), "verified_chromium_references": len(fixtures),
                          "original_observations_sha256": MANIFEST_SHA, "desktop_viewport": list(VIEWPORT)}))
        return 0
    executable = args.zig.resolve(strict=True)
    renderer = args.renderer.resolve(strict=True)
    for path in (executable, renderer):
        if not path.is_file() or not os.access(path, os.X_OK):
            parser.error("candidate or renderer is not executable")
    modes = ("desktop",) if args.desktop_only else ("desktop", "scripted")
    print(json.dumps(replay(prior, fixtures, executable, renderer, args.out.resolve(), modes, args.timeout)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
