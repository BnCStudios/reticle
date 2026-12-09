#!/usr/bin/env python3
"""Authored overflow-wrap geometry controls; these are not WPT score credit."""
from __future__ import annotations

import argparse
import importlib.util
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread

from playwright.sync_api import sync_playwright


def load_profile(root):
    script = root / "zig-browser-compliance-v5/standards/goal-css54/linked-style-ahem-proof.py"
    loader = importlib.util.spec_from_file_location("ahem_profile", script)
    profile = importlib.util.module_from_spec(loader)
    loader.loader.exec_module(profile)
    return profile


def document(rule, markup):
    return (
        '<!doctype html><html><head><meta charset="utf-8">'
        '<link rel="stylesheet" href="/fonts/ahem.css">'
        "<style>html,body{margin:0}p{margin:0;font:20px/1 Ahem;"
        "color:green;background:#ddd}div{background:white}" + rule +
        "</style></head><body>" + markup + "</body></html>"
    ).encode()


def pair(rule, text, width, lines, parent=""):
    return (
        document("p{" + rule + "}" + parent, f'<p id="probe">{text}</p>'),
        document(f"p{{width:{width}px}}", f'<p id="probe">{"<br>".join(lines)}</p>'),
        (width, 20 * len(lines)),
    )


CASES = {
    "ordinary_break_before_emergency": pair(
        "width:60px;overflow-wrap:anywhere", "XX XXXXXXXXX", 60, ("XX", "XXX", "XXX", "XXX")
    ),
    "break_word_constrained_wrap": pair(
        "width:60px;overflow-wrap:break-word", "XXXXXXXXX", 60, ("XXX", "XXX", "XXX")
    ),
    "legacy_alias_same_cascade_lane": pair(
        "width:60px;overflow-wrap:normal;word-wrap:break-word", "XXXXXXXXX", 60, ("XXX", "XXX", "XXX")
    ),
    "anywhere_shrinks_min_content": pair(
        "width:min-content;overflow-wrap:anywhere", "XX XXXXXX", 20, ("X",) * 8
    ),
    "break_word_does_not_shrink_min_content": pair(
        "width:min-content;overflow-wrap:break-word", "XX XXXXXX", 120, ("XX", "XXXXXX")
    ),
    "normal_min_content_unchanged": pair(
        "width:min-content;overflow-wrap:normal", "XX XXXXXX", 120, ("XX", "XXXXXX")
    ),
    "max_content_unchanged": pair(
        "width:max-content;overflow-wrap:anywhere", "XX XXXXXX", 180, ("XX XXXXXX",)
    ),
    "inherited_anywhere": pair(
        "width:60px", "XXXXXX", 60, ("XXX", "XXX"), "body{overflow-wrap:anywhere}"
    ),
    "nowrap_blocks_emergency_when_not_needed": pair(
        "width:min-content;white-space:nowrap;overflow-wrap:anywhere", "XX XXXXXX", 180, ("XX XXXXXX",)
    ),
    "hard_break_followed_by_collapsible_space": pair(
        "width:60px;overflow-wrap:anywhere", "XX <br> XXXXX", 60, ("XX", "XXX", "XX")
    ),
}

DENIED = {
    "glyph_larger_than_line": document("p{width:10px;overflow-wrap:anywhere}", "<p>X</p>"),
    "unimplemented_break_opportunities": document("p{width:60px;overflow-wrap:anywhere}", "<p>XX-XXXX</p>"),
    "inline_wrap_policy_changes": document(
        "p{width:60px;overflow-wrap:anywhere}span{overflow-wrap:normal}", "<p>XX<span>XXXXX</span></p>"
    ),
    "styled_hard_break_changes_strut": document(
        "p{width:60px}br{font-size:10px}", "<p>XX<br>XX</p>"
    ),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    h = load_profile(args.root.resolve(strict=True))
    m, w = h.m, h.wpt
    candidate = args.candidate.resolve(strict=True)
    pin = m.digest(candidate)
    assert m.digest(m.CHROME) == m.helper.CHROME_SHA
    resources = {}
    for route, (_, sha, mime) in h.AHEM_PINS.items():
        data = (m.SOURCE / route[1:]).read_bytes()
        assert m.sha(data) == sha
        resources[route] = data, mime
    for key, (lhs, rhs, _) in CASES.items():
        resources[f"/{key}/test"] = lhs, "text/html"
        resources[f"/{key}/ref"] = rhs, "text/html"

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            value = resources.get(self.path)
            if value is None:
                self.send_error(404)
                return
            data, mime = value
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(data)))
            self.send_header(
                "Content-Security-Policy",
                "default-src 'none'; style-src 'unsafe-inline' 'self'; font-src 'self'; base-uri 'none'; form-action 'none'",
            )
            self.end_headers()
            self.wfile.write(data)

    profile = (*h.PROFILE, "--recover-static-html", *h.AHEM_FLAGS)
    report = {"authored_controls_do_not_count": True, "candidate_sha256": pin,
              "chromium_sha256": m.helper.CHROME_SHA, "cases": {}, "atomic_refusals": {}}
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server, sync_playwright() as pw:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        origin = f"http://127.0.0.1:{server.server_port}"
        browser = pw.chromium.launch(executable_path=str(m.CHROME), headless=True, chromium_sandbox=True,
                                     args=["--disable-background-networking", "--disable-sync"])
        try:
            for key, (lhs, rhs, expected) in CASES.items():
                with TemporaryDirectory(prefix="wrap-controls-") as temp:
                    path = Path(temp)
                    native = [w.zig_pixels(candidate, m.RASTER, doc, path, side, native_args=profile)
                              for side, doc in zip(("test", "ref"), (lhs, rhs), strict=True)]
                    assert all(not isinstance(image, dict) for image in native), (key, native)
                    assert all(b'href="#nt3-' in (path / f"{side}.svg").read_bytes()
                               for side in ("test", "ref")), key
                    page = browser.new_page(viewport={"width": 800, "height": 600}, device_scale_factor=1)
                    page.route("**/*", lambda route: route.continue_() if any(route.request.url == origin + p for p in resources) else route.abort())
                    observed, images = [], []
                    try:
                        for side in ("test", "ref"):
                            page.goto(f"{origin}/{key}/{side}")
                            page.evaluate("document.fonts.ready")
                            observed.append(tuple(page.locator("#probe").evaluate(
                                "el => [el.getBoundingClientRect().width, el.getBoundingClientRect().height]"
                            )))
                            png = path / f"chrome-{side}.png"
                            page.screenshot(path=png)
                            from PIL import Image
                            with Image.open(png) as image:
                                images.append(image.convert("RGB").tobytes())
                    finally:
                        page.close()
                    assert observed == [expected, expected], (key, observed, expected)
                    assert images[0] == images[1], key
                    rendered = w.pair_status(*native, "==")
                    assert rendered["status"] == "pass", (key, rendered)
                    report["cases"][key] = {"size_css_px": expected, "chromium": "exact_same_pixels",
                                            "native": rendered, "fixture_sha256": [m.sha(lhs), m.sha(rhs)]}
        finally:
            browser.close()
            server.shutdown()
            thread.join()
    for key, fixture in DENIED.items():
        p = subprocess.run([str(candidate), "snapshot", "--viewport", "800", "600", *profile],
                           input=fixture, capture_output=True, timeout=8)
        assert p.returncode and not p.stdout, key
        report["atomic_refusals"][key] = p.stderr.decode().splitlines()[-1]
    assert m.digest(candidate) == pin
    args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(f"{len(CASES)} authored pixel/geometry pairs, {len(DENIED)} atomic refusals")


if __name__ == "__main__":
    main()
