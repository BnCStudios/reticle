"""Run the pinned, script-free WPT reftest in Chromium and probe native support."""
from __future__ import annotations
import argparse
import contextlib
import hashlib
import io
import json
from pathlib import Path
import re
import shutil
import xml.etree.ElementTree as ET
import subprocess
from tempfile import TemporaryDirectory

from verify_wpt import main as verify

ROOT = Path(__file__).resolve().parent
VERSION = "158.0.8127.107"
WIDTH, HEIGHT = 800, 600

def screenshot(browser, source, picture, profile):
    cmd = [str(browser), "--headless", "--disable-background-networking", "--disable-sync",
           "--no-first-run", "--no-default-browser-check", "--force-device-scale-factor=1",
           f"--window-size={WIDTH},{HEIGHT}", f"--screenshot={picture}",
           f"--user-data-dir={profile}", source.as_uri()]
    subprocess.run(cmd, capture_output=True, check=True, timeout=35)
    from PIL import Image
    with Image.open(picture) as im:
        image=im.convert("RGB")
    if image.size != (WIDTH, HEIGHT):
        raise ValueError("Chromium screenshot viewport mismatch.")
    pixels=image.tobytes()
    green=sum(1 for red,g,blue in zip(pixels[::3],pixels[1::3],pixels[2::3])
              if g > red + 15 and g > blue + 15)
    if green < 30 or len(image.getcolors(1) or [])==1:
        raise ValueError("Screenshot lacks convincing visible green text; cannot count a blank match.")
    return pixels,green

def render_native_svg(executable, svg):
    if len(svg) > 4_000_000 or re.search(r'<!|url\(\s*["\']?[^#]', svg, re.I):
        raise ValueError("Unsafe or oversized native SVG.")
    root=ET.fromstring(svg)
    allowed={"svg","rect","defs","g","clipPath","path","use","linearGradient","radialGradient","stop","line","text","filter","feGaussianBlur","mask","pattern"}
    if root.tag!="{http://www.w3.org/2000/svg}svg":
        raise ValueError("Unexpected native SVG root.")
    if root.attrib.get("viewBox")!=f"0 0 {WIDTH} {HEIGHT}":
        raise ValueError("Unexpected native SVG viewBox.")
    for element in root.iter():
        if not element.tag.startswith("{http://www.w3.org/2000/svg}") or element.tag.rsplit("}",1)[-1] not in allowed:
            raise ValueError(f"Unexpected SVG element: {element.tag}")
        for attr,value in element.attrib.items():
            key=attr.rsplit("}",1)[-1].lower()
            if key.startswith("on") or key in ("base","style") or key=="href" and not value.startswith("#"):
                raise ValueError("Active or nonlocal SVG attributes are not allowed.")
    with TemporaryDirectory(prefix="zig-svg-reftest-") as tmp:
        workspace=Path(tmp)
        source=workspace/"frame.svg"; picture=workspace/"pixels.png"
        source.write_text(svg,encoding="utf-8")
        subprocess.run([str(executable),str(source),"--batch-process",
                        "--export-area-page","--export-type=png",f"--export-filename={picture}",
                        f"--export-width={WIDTH}",f"--export-height={HEIGHT}"],
                       capture_output=True,check=True,timeout=30)
        from PIL import Image
        with Image.open(picture) as im:
            image=im.convert("RGB")
    if image.size!=(WIDTH,HEIGHT):
        raise ValueError("SVG raster adapter gave wrong viewport.")
    pixels=image.tobytes()
    green=sum(1 for r,g,b in zip(pixels[::3],pixels[1::3],pixels[2::3]) if g>r+15 and g>b+15)
    if green<30:
        raise ValueError("Native raster lacks visible green foreground; no blank-pass result.")
    return pixels,green

def native_result(zig, path, rasterizer):
    if zig is None:
        return {"status":"not_run"}, None
    p=subprocess.run([str(zig),"snapshot","--viewport",str(WIDTH),str(HEIGHT)],
                     input=path.read_bytes(),capture_output=True,timeout=8)
    if p.returncode:
        error=p.stderr.decode(errors="replace").strip()
        return {"status":"unsupported" if "Unsupported" in error else "not_run", "stage":"parse_style_and_layout", "exit":p.returncode,
                "published_partial_frame":bool(p.stdout),"reason":error[:300]}, None
    doc=json.loads(p.stdout)
    if doc.get("schema")!="zig-styled-browser/1" or doc.get("viewport")!={"width":WIDTH,"height":HEIGHT}:
        raise ValueError("Native viewport or schema disagrees.")
    digest=hashlib.sha256(doc["svg"].encode()).hexdigest()
    if rasterizer is None:
        return {"status":"svg_only","svg_sha256":digest,"reason":"No test-only Inkscape raster adapter."}, None
    try:
        pixels,green=render_native_svg(rasterizer,doc["svg"])
        return {"status":"rendered","svg_sha256":digest,"rgb_sha256":hashlib.sha256(pixels).hexdigest(),
                "green_pixels":green},pixels
    except (OSError,ValueError,ET.ParseError,subprocess.SubprocessError) as exc:
        return {"status":"not_run","svg_sha256":digest,"reason":f"Raster capture rejected: {exc}"[:300]},None

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--zig",type=Path)
    p.add_argument("--svg-rasterizer",type=Path,help="test-only Inkscape executable (auto-detected if available)")
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    result_file=a.output.resolve()
    # Execute the existing manifest, exact hash, and rel=match verification before any browser action.
    stdout=io.StringIO()
    with contextlib.redirect_stdout(stdout):
        verify()
    enrolled=json.loads(stdout.getvalue())
    base=ROOT/"fixture/wpt"
    paths={key:(base/enrolled[key]).resolve() for key in ("test","reference")}
    for text in (source.read_text(encoding="utf-8") for source in paths.values()):
        if re.search(r"<script|\bsrc\s*=|url\s*\(|@import|<iframe|<object",text,re.I):
            raise ValueError("Only script-free self-contained source fixtures are enrolled.")
    browser=a.chromium.resolve(strict=True)
    version=subprocess.run([str(browser),"--version"],capture_output=True,check=True,
                           timeout=6,encoding="utf-8").stdout.strip()
    if not re.fullmatch(r"(?:Chromium|Google Chrome(?: for Testing)?|Chrome Headless Shell|HeadlessChrome) "+re.escape(VERSION),version):
        raise ValueError("Chromium version does not match this pinned reftest.")
    with TemporaryDirectory(prefix="zig-wpt-reftest-") as tmp:
        root=Path(tmp)
        first,g1=screenshot(browser,paths["test"],root/"test.png",root/"test-profile")
        second,g2=screenshot(browser,paths["reference"],root/"reference.png",root/"ref-profile")
    different=sum(first[i:i+3]!=second[i:i+3] for i in range(0,len(first),3))
    adapter=a.svg_rasterizer or shutil.which("inkscape")
    projections={k:native_result(a.zig.resolve() if a.zig else None,path,adapter) for k,path in paths.items()}
    test_pix,ref_pix=projections["test"][1],projections["reference"][1]
    native_diff=None if test_pix is None or ref_pix is None else sum(
        test_pix[i:i+3]!=ref_pix[i:i+3] for i in range(0,len(test_pix),3))
    native_status="not_run" if native_diff is None else ("pass" if native_diff==0 else "fail")
    result={"schema":1,"suite":"WPT pinned reftest subset (custom local runner, not wptrunner)",
            "revision":enrolled["revision"],"test":enrolled["test"],"reference":enrolled["reference"],
            "viewport":{"width":WIDTH,"height":HEIGHT,"device_scale_factor":1},
            "chromium":{"version":VERSION,"launcher_sha256":hashlib.sha256(browser.read_bytes()).hexdigest(),
                        "status":"pass" if different==0 else "fail","different_pixels":different,
                        "green_test_pixels":g1,"green_reference_pixels":g2,
                        "test_rgb_sha256":hashlib.sha256(first).hexdigest(),
                        "reference_rgb_sha256":hashlib.sha256(second).hexdigest()},
            "zig":{"pixel_comparison":native_status,"different_pixels":native_diff,
                   "paint_scope":"Burin SVG rendered by a test-only Inkscape adapter; internal test/reference equality, not cross-engine raster equality.",
                   "test":projections["test"][0],"reference":projections["reference"][0]}}
    result_file.write_text(json.dumps(result,indent=2)+"\n",encoding="utf-8")
    print(result["chromium"]["status"], result["chromium"]["different_pixels"], projections["test"][0]["status"], native_status)
    # Chrome-only success cannot satisfy a native WPT reftest gate.
    return 1 if different or native_status=="fail" else 0 if native_status=="pass" else 2

if __name__=="__main__":
    raise SystemExit(main())
