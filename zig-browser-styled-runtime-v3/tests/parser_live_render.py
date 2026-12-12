"""Test parser-time DOM edits in the installed first-frame SVG, against stock Chrome."""
import argparse
import base64
from hashlib import sha256 as hasher
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET

from PIL import Image
from playwright.sync_api import sync_playwright

CHROMIUM_158 = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
BASE = ["snapshot", "--certify-static", "--standards-body-flow", "--viewport", "160", "90"]
RECOVERY = BASE + ["--recover-static-html"]
ACTIVE = RECOVERY + ["--parser-live-dom"]
SCOPE = "static-css-admission-v1/standards-body/live-parser-inline-dom"
FIXTURES = Path(__file__).resolve().with_name("parser_live_fixtures")
REFERENCE = "https://parser-live.invalid/fixture"
NS = "{http://www.w3.org/2000/svg}"
SIZE = (160, 90)

# Authored pixels/geometry independent of the test browser or engine output.
CASES = {
    "reflected-attributes": [("after", (0, 0, 72, 30), "#166534")],
    "removal-changes-selector-topology": [
        ("retained", (0, 0, 55, 22), "#1d4ed8"), ("later", (0, 22, 40, 9), "#be123c"),
    ],
    "cascade-preserves-immutable-style-order": [("label", (0, 0, 21, 15), "#166534")],
}


def sha(data):
    return hasher(data).hexdigest()


def read_pixels(png):
    image = Image.open(BytesIO(png)).convert("RGB")
    assert image.size == SIZE, image.size
    return image.tobytes()


def rgb(hex_):
    return tuple(bytes.fromhex(hex_[1:]))


def authored_pixels(boxes):
    image = Image.new("RGB", SIZE, "white")
    for _, (x, y, w, h), color in boxes:
        image.paste(rgb(color), (x, y, x + w, y + h))
    return image.tobytes()


def view(context, source, paths=(), scripts=True, svg=False):
    # No URL provided by the document is ever fetched. Only the exact fixture
    # navigation is fulfilled, with an exact CSP allowlist for its own script.
    script_hashes = re.findall(br"<script>(.*?)</script>", source, re.S) if scripts and not svg else []
    csp = "default-src 'none'; style-src 'unsafe-inline'; script-src " + (
        " ".join("'sha256-" + base64.b64encode(hasher(src).digest()).decode() + "'" for src in script_hashes)
        if script_hashes else "'none'"
    )
    unexpected = []
    errors = []
    page = context.new_page()
    page.on("pageerror", lambda error: errors.append(str(error)))

    def handle(route):
        if route.request.url == REFERENCE and route.request.resource_type == "document":
            route.fulfill(status=200, body=source, headers={
                "Content-Type": "image/svg+xml" if svg else "text/html; charset=utf-8",
                "Content-Security-Policy": csp,
            })
        else:
            unexpected.append(route.request.url)
            route.abort()

    page.route("**/*", handle)
    try:
        page.goto(REFERENCE, wait_until="load")
        geometry = page.evaluate("""ids => Object.fromEntries(ids.map(id => {
            const element = document.getElementById(id);
            if (!element) return [id, null];
            const r = element.getBoundingClientRect();
            return [id, [[r.x, r.y, r.width, r.height], getComputedStyle(element).backgroundColor]];
        }))""", paths)
        pixels = read_pixels(page.screenshot(animations="disabled"))
        assert errors == unexpected == [], (errors, unexpected)
        return pixels, geometry
    finally:
        page.close()


def run(exe, flags, source):
    return subprocess.run([exe, *flags], input=source, capture_output=True, timeout=15)


def expect_native(exe, source, boxes, stock_pixels, context):
    result = run(exe, ACTIVE, source)
    assert result.returncode == 0 and not result.stderr, result.stderr
    # Only the surface is returned. Original HTML and inert parser-time source
    # remain local even when their stream affects a visible CSS cascade.
    for marker in (b"source-only-html-marker-5c56", b"source-only-js-marker-1cce"):
        assert marker not in result.stdout + result.stderr, marker
    frame = json.loads(result.stdout)
    cert = frame["certificate"]
    assert cert["document_sha256"] == sha(source) and cert["scope"] == SCOPE, cert
    assert frame["viewport"] == {"width": SIZE[0], "height": SIZE[1]} and frame["actions"] == [], frame
    svg = ET.fromstring(frame["svg"])
    backgrounds = {}
    for node in svg.iter(NS + "rect"):
        fill = node.attrib.get("fill")
        if fill is not None:
            # SVG rect x/y default to zero; the real canvas rect omits them.
            key = (float(node.attrib.get("x", "0")), float(node.attrib.get("y", "0")),
                   float(node.attrib["width"]), float(node.attrib["height"]))
            backgrounds[key] = fill
    for _, rect, ink in boxes:
        assert backgrounds[rect] == ink, (rect, ink, backgrounds)
    native_pixels, _ = view(context, frame["svg"].encode(), svg=True)
    assert native_pixels == stock_pixels, (sha(native_pixels), sha(stock_pixels))
    return {"native_frame_sha256": sha(result.stdout), "native_rgb_sha256": sha(native_pixels)}


def default_frame(exe, source, reference, context):
    # Same original source and normal product command, without the active
    # modifier. The ordinary profile must remain inert and byte-stable.
    result = run(exe, BASE, source)
    assert result.returncode == 0 and not result.stderr, result.stderr
    frame = json.loads(result.stdout)
    assert frame["certificate"]["document_sha256"] == sha(source)
    assert frame["certificate"]["scope"] != SCOPE and frame["actions"] == []
    pixels, _ = view(context, frame["svg"].encode(), svg=True)
    assert pixels == reference, (sha(pixels), sha(reference))
    return result.stdout


def visible_script_source():
    return (
        b'<!doctype html><style>html,body{margin:0;background:white}'
        b'div{width:20px;height:10px;background:#fa0000}'
        b'script{display:block;width:134px;height:17px;color:transparent;background:#f5d000}'
        b'</style><div id="mark"></div>'
        b'<script>document.getElementById("mark").id="partial";</script>'
    )


def holds(exe):
    prefix = b'<!doctype html><style>body{margin:0}div{height:10px;background:red}</style><div id="mark"></div>'
    good_edit = b'document.getElementById("mark").id="partial";'
    script = lambda code: b"<script>" + code + b"</script>"
    bad = {
        "script-off default": (RECOVERY, prefix + script(good_edit), "UnsupportedRecoveredDocumentScope"),
        "missing opt-in": (BASE + ["--parser-live-dom"], prefix + script(good_edit), "usage: zig-styled-browser"),
        "missing live script": (ACTIVE, prefix, "UnsupportedParserLiveScriptCount"),
        "refused-after-earlier-edit": (ACTIVE, prefix + script(good_edit + b'document.querySelector("body > div");'), None),
        "resource-capability-after-earlier-edit": (ACTIVE, prefix + script(good_edit + b'document.querySelector("div").setAttribute("src","/never");'), None),
        "root-removal-after-earlier-edit": (ACTIVE, prefix + script(good_edit + b"document.documentElement.remove();"), None),
        "multiple-realms-after-earlier-edit": (ACTIVE, prefix + script(good_edit) + script(b'void 1;'), "UnsupportedCrossScriptDomRealm"),
        "active external classic": (ACTIVE, prefix + b'<script src="/never.js"></script>', "UnsupportedParserScriptAttributes"),
        "no stylesheet transport": (ACTIVE, prefix + b'<style>@import "/never.css";</style>' + script(good_edit), None),
        "unknown publisher layout": (ACTIVE, prefix + b'<iframe src="/never"></iframe>' + script(good_edit), "UnsupportedRecoveredDocumentScope"),
        "real visible script ink unsupported": (ACTIVE, visible_script_source(), "UnsupportedParserLiveMetadataDisplay"),
        "input limit": (ACTIVE, b" " * (64 * 1024 + 1), "InputLimit"),
    }
    outcomes = {}
    for name, (flags, source, diagnostic) in bad.items():
        result = run(exe, flags, source)
        assert result.returncode != 0 and not result.stdout and result.stderr, (name, result)
        if diagnostic:
            assert diagnostic.encode() in result.stderr, (name, result.stderr)
        outcomes[name] = result.stderr.decode().splitlines()[-1]
    return outcomes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native", type=Path, help="installed zig-styled-browser; omit for Chromium-only preflight")
    parser.add_argument("--retention-baseline", type=Path, help="known prior installed CLI for ordinary snapshot byte retention")
    parser.add_argument("--chromium", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    chrome = args.chromium.resolve(strict=True)
    assert sha(chrome.read_bytes()) == CHROMIUM_158
    exe = args.native.resolve(strict=True) if args.native else None
    old = args.retention_baseline.resolve(strict=True) if args.retention_baseline else None
    results = {}
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=chrome, chromium_sandbox=True,
                                    args=["--disable-background-networking", "--disable-sync"])
        context = browser.new_context(
            viewport={"width": SIZE[0], "height": SIZE[1]}, device_scale_factor=1,
            offline=True, service_workers="block",
        )
        for label, boxes in CASES.items():
            source = (FIXTURES / (label + ".html")).read_bytes()
            ids = [id_ for id_, _, _ in boxes]
            stock, geometry = view(context, source, ids)
            inert, _ = view(context, source, ids, scripts=False)
            assert stock == authored_pixels(boxes) and stock != inert, (label, geometry)
            for id_, bounds, fill in boxes:
                assert geometry[id_] == [list(bounds), f"rgb({', '.join(map(str, rgb(fill)))})"], (id_, geometry)
            results[label] = {"source_sha256": sha(source), "chromium_rgb_sha256": sha(stock),
                              "chromium_inert_sha256": sha(inert), "chromium_geometry": geometry}
            original = default_frame(old, source, inert, context) if old else None
            if original is not None:
                results[label]["baseline_default_frame_sha256"] = sha(original)
            if exe:
                results[label].update(expect_native(exe, source, boxes, stock, context))
                current = default_frame(exe, source, inert, context)
                if original is not None:
                    assert current == original, label
                results[label]["candidate_default_frame_sha256"] = sha(current)
        deliberate_hold = visible_script_source()
        visible_script, _ = view(context, deliberate_hold)
        assert visible_script == authored_pixels([
            ("mark", (0, 0, 20, 10), "#fa0000"), ("script", (0, 10, 134, 17), "#f5d000"),
        ])
        browser.close()
    report = {
        "scope": "authored local initial paint; no additional original website or standards credit",
        "chromium_sha256": CHROMIUM_158, "installed_native_verified": exe is not None,
        "installed_default_retention_verified": exe is not None and old is not None,
        "fixtures": results, "holds": holds(exe) if exe else None,
        "chrome_real_visible_script_hold": {"source_sha256": sha(deliberate_hold), "rgb_sha256": sha(visible_script)},
    }
    args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(f"{len(results)} same-byte Chromium controls; installed native: {exe is not None}")


if __name__ == "__main__":
    main()
