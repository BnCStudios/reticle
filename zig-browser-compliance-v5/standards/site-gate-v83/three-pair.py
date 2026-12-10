#!/usr/bin/env python3
"""Replay independently recovered exact historical Three.js CSS, scripts off."""
import argparse
import importlib.util
from io import BytesIO
import json
from pathlib import Path
from PIL import Image

EXPECTED_BACKGROUND = "76ed5c9c326ba62322d464a22d3fcf7b76c7352c6d33badc36ccea7a33325e97"
UPSTREAM = "https://github.com/mrdoob/three.js/blob/9bf6d406a111e04d3cd7bb0bf772e5f575842420/examples/main.css"
SHEET_BLOB_SHA = "d496122b4cfb54f811495bd9f80ca48151beeb3b"
HTML_SHA = "022a3727ba58f70020ab9a48ac27d510e4881426f75db6d5838f044e1ed18430"
CSS_SHA = "57bbd270f4befef0dc767537cd803c30cab549f84aac1bbe86c748520bdfc3fe"
ORIGIN = "https://threejs.org"
DOC = "/examples/webgl_geometry_cube.html"
SHEET = "/examples/main.css"

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ["project","dashboard-tool","stylesheet","renderer","chromium","out"]:
        p.add_argument("--"+name,type=Path,required=True)
    a = p.parse_args()
    spec = importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
    pair=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pair)
    harness=pair.import_fixture(a.project/"site-comparison-v23/replay.py")
    # These substitutions only make the generic offline pair driver serve the
    # exact two Three.js pins; the historical document itself is unchanged.
    pair.ORIGIN=ORIGIN
    pair.DOC=DOC
    pair.ASSETS={DOC:("three-js-webgl-demo.html","text/html",HTML_SHA),
                 SHEET:("main.css","text/css",CSS_SHA)}
    files={DOC:(a.project/"site-comparison-v17/working-inputs/three-js-webgl-demo.html").read_bytes(),
           SHEET:a.stylesheet.read_bytes()}
    for route,blob in files.items():
        if pair.sha(blob)!=pair.ASSETS[route][2]:
            raise ValueError("Exact capture SHA mismatch: "+route)
    if len(files[SHEET])!=1403: raise ValueError("Stylesheet length mismatch")
    chrome=a.chromium.resolve(strict=True)
    if pair.sha(chrome.read_bytes())!=pair.CHROMIUM_SHA: raise ValueError("Chromium pin mismatch")
    a.out.mkdir(parents=True,exist_ok=False)
    # Strict project gate still rejects flat results: only this hash-pinned
    # known scripts-off profile permits its measured all-black background.
    def known_flat_size(data):
        with Image.open(BytesIO(data)) as rendered:
            if rendered.format!="PNG" or rendered.size!=pair.VIEW:
                raise ValueError("Invalid pinned PNG")
            rendered.verify()
        with Image.open(BytesIO(data)) as rendered:
            rgba=rendered.convert("RGBA")
            if rgba.getextrema()[3]!=(255,255) or pair.sha(rgba.convert("RGB").tobytes())!=EXPECTED_BACKGROUND:
                raise ValueError("Known opaque black frame changed")
            return rendered.size
    harness.png_size=known_flat_size
    reference, ref_info=pair.chromium(chrome,files)
    known_flat_size(reference)
    native,native_image=pair.native(a.renderer.resolve(strict=True),harness,files,
                                   Path("/usr/bin/inkscape"),a.out,'zig')
    result=dict(schema=1,url=ORIGIN+DOC,viewport=list(pair.VIEW),upstream_stylesheet=UPSTREAM,
                upstream_stylesheet_git_blob=SHEET_BLOB_SHA,
                assets={ORIGIN+p:pair.sha(b) for p,b in files.items()},chromium=ref_info,zig=native,
                exact_rgb_equal=bool(native_image),rgb_sha256=EXPECTED_BACKGROUND if native_image else None,
                webgl_executed=False,
                limitation="Offline scripts-off black background. Original JavaScript/WebGL demo is not executed; no cube or live page parity.")
    if native_image:
        (a.out/"chromium.png").write_bytes(reference)
    (a.out/"report.json").write_text(json.dumps(result,indent=2)+"\n")
    print(json.dumps(result,indent=2))
if __name__=="__main__":
    main()
