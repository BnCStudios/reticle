#!/usr/bin/env python3
"""Real loopback delayed JPEG, unchanged native/RGB comparison, no response stubs."""
import argparse
import base64
import hashlib
import http.server
import io
import json
import os
import select
import struct
import subprocess
import threading
from contextlib import contextmanager
from pathlib import Path

ORIGIN = "https://responsive-fixture.invalid"
DOCUMENT = "/fixture"
SHEET = "/owned.css"
IMAGE = "/selected.jpg"
WIDTH, HEIGHTS = 1280, (800, 1000)
HTML = b"""<!doctype html><html><head><title>Responsive resource</title><link rel="stylesheet" href="/owned.css"></head><body><div class="marker"></div><div class="spacer"></div><img alt="Fixture" loading="lazy" src="/selected.jpg" srcset="/selected.jpg 64w" sizes="64px"></body></html>"""
CSS = b"""body { margin: 0; background-color: #fff; }
.marker { display: block; width: 72px; height: 24px; background-color: #d21d7d; }
.spacer { display: block; height: 1100px; }
img { display: block; width: 64px; height: 32px; }
"""

JPEG = base64.b64decode("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUEBAQEAwUEBAQGBQUGCA0ICAcHCBALDAkNExAUExIQEhIUFx0ZFBYcFhISGiMaHB4fISEhFBkkJyQgJh0gISD/2wBDAQUGBggHCA8ICA8gFRIVICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICD/wAARCAAgAEADASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAb/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFgEBAQEAAAAAAAAAAAAAAAAAAAQH/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AhQE7KgAAAAAAAAAAAAAH/9k=")
WRONG_WIDTH_JPEG = base64.b64decode("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUEBAQEAwUEBAQGBQUGCA0ICAcHCBALDAkNExAUExIQEhIUFx0ZFBYcFhISGiMaHB4fISEhFBkkJyQgJh0gISD/2wBDAQUGBggHCA8ICA8gFRIVICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICD/wAARCAAgADADASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAb/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFgEBAQEAAAAAAAAAAAAAAAAAAAQH/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AhQE7KgAAAAAAAAAH/9k=")


def sha(body):
    return hashlib.sha256(body).hexdigest()


def capture_hash(html, css):
    out = hashlib.sha256(b"offline-css-image-capture/v1\0")
    for value in (ORIGIN.encode(), DOCUMENT.encode(), html, css):
        out.update(struct.pack("<Q", len(value)))
        out.update(value)
    return out.hexdigest()


@contextmanager
def fixture(*, html=HTML, css=CSS, image_bytes=JPEG, late="positive"):
    release, requested = threading.Event(), threading.Event()
    requests = []
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            requests.append((self.path, self.headers.get("Accept", "")))
            if self.path == DOCUMENT:
                body, mime = html, "text/html"
            elif self.path == SHEET:
                body, mime = css, "text/css"
            elif self.path == IMAGE:
                requested.set()
                release.wait(8)
                if late == "silence":
                    return
                if late == "partial":
                    body, mime = image_bytes[:64], "image/jpeg"
                elif late == "redirect":
                    self.send_response(302)
                    self.send_header("Location", "/unexpected.jpg")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                else:
                    body, mime = image_bytes, "image/jpeg"
            else:
                self.send_response(404)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(image_bytes) if self.path == IMAGE and late == "partial" else len(body)))
            self.end_headers()
            try:
                self.wfile.write(body)
            except BrokenPipeError:
                pass

    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler) as listener:
        worker = threading.Thread(target=listener.serve_forever, kwargs={"poll_interval": 0.03}, daemon=True)
        worker.start()
        try:
            yield (listener.server_address[1], release, requested, requests)
        finally:
            release.set()
            listener.shutdown()
            worker.join(2)


def cmd(native, port, height, *, html=HTML, stylesheet=CSS, pin=JPEG, staged=True, path=IMAGE):
    command = [native, str(port), "--document-path", DOCUMENT, "--capture-origin", ORIGIN,
               "--capture-sheet", SHEET, "--certify-static", "--fixed-first-frame", "--standards-body-flow",
               "--viewport", str(WIDTH), str(height), "--capture-image-input", capture_hash(html, stylesheet)]
    if pin is not None:
        command += ["--expect-image-jpeg-header", path, sha(pin), str(len(pin))]
    if staged:
        command += ["--trace-responsive-lease", path]
    return command


def prior_complete(native, height):
    with fixture() as (port, release, _, seen):
        release.set()
        done = subprocess.run(cmd(native, port, height, staged=False), capture_output=True, timeout=12)
        assert done.returncode == 0, done.stderr.decode()
        frame = json.loads(done.stdout)
        assert frame["schema"] == "zig-styled-browser/1" and frame["certificate"] and frame["svg"]
        assert [p for p, a in seen] == [DOCUMENT, SHEET, IMAGE]
        return frame["svg"], sha(done.stdout.rstrip(b"\n"))


def staged_gate(native, height, *, wire=JPEG, pin=JPEG, late="positive", expected=None):
    with fixture(image_bytes=wire, late=late) as (port, release, requested, seen):
        proc = subprocess.Popen(cmd(native, port, height, pin=pin), stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=os.environ)
        try:
            assert select.select([proc.stdout], [], [], 8)[0], "no first row from installed CLI"
            first = proc.stdout.readline()
            assert first, proc.stderr.read().decode()
            stage = json.loads(first)
            assert stage["schema"] == "zig-styled-browser/responsive-in-flight/1"
            assert stage["state"] == "in_flight_aperture" and requested.wait(0.25) and not release.is_set()
            assert stage["layout_generation"] == 1 and stage["viewport"] == {"width": WIDTH, "height": height}
            assert stage["upper_bound_px64"]["top"] == 1124 * 64 and not stage["reserve_is_fallback"]
            assert stage["document_sha256"] == sha(HTML) and stage["capture_sha256"] == capture_hash(HTML, CSS)
            assert sha(stage["svg"].encode()) == stage["native_paint_sha256"]
            assert not ({"certificate", "actions", "document_height", "body_geometry"} & stage.keys())
            assert len(stage["request_sha256"]) == len(stage["lease_sha256"]) == 64
            assert seen == [(DOCUMENT, "text/html"), (SHEET, "text/css"), (IMAGE, "image/jpeg" if pin else "image/*")], seen
            if late != "silence":
                release.set()
            out, err = proc.communicate(timeout=6)
            assert proc.returncode == 0, (out.decode(), err.decode())
            terminal = [json.loads(row) for row in out.splitlines()]
            assert len(seen) == 3, seen  # no redirect/retry/reload
            assert terminal, out
            for row in terminal:
                assert row["request_sha256"] == stage["request_sha256"]
                assert row["lease_sha256"] == stage["lease_sha256"]
            if expected == "complete":
                assert [row["state"] for row in terminal] == ["reflow_required", "native_initial_reflow"]
                invalid, final = terminal
                assert invalid["invalidates_layout_generation"] == 1 and invalid["response_sha256"] == sha(wire)
                assert final["layout_generation"] == 2 and final["svg"] == stage["svg"]
                assert sha(final["svg"].encode()) == final["native_paint_sha256"]
                assert final["native_snapshot_sha256"] == prior_complete(native, height)[1]
            else:
                states = ["reflow_required", "blocked"] if expected == "unsupported" else ["blocked"]
                assert [row["state"] for row in terminal] == states
                assert all("svg" not in row and "certificate" not in row for row in terminal)
                if expected == "unsupported":
                    assert terminal[0]["observed_width"] == 48
                assert terminal[-1]["invalidates_layout_generation"] == 1
            return stage["svg"], [row["state"] for row in terminal]
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(2)


def no_lease(native, height, label):
    kwargs, command = {}, {}
    if label == "visible":
        kwargs["css"] = CSS.replace(b"1100px", b"100px")
        command["stylesheet"] = kwargs["css"]
    elif label == "boundary":
        kwargs["css"] = CSS.replace(b"1100px", str(height - 24).encode() + b"px")
        command["stylesheet"] = kwargs["css"]
    elif label == "eager":
        kwargs["html"] = HTML.replace(b'loading="lazy"', b'loading="eager"')
        command["html"] = kwargs["html"]
    elif label == "wrong-selection":
        command["path"] = "/not-selected.jpg"
    elif label == "altered-source":
        kwargs["css"] = CSS.replace(b"1100px", b"1101px")
    else:
        raise AssertionError(label)
    with fixture(**kwargs) as (port, release, _, seen):
        release.set()
        out = subprocess.run(cmd(native, port, height, **command), capture_output=True, timeout=12)
        assert out.returncode != 0 and not out.stdout, (label, out.stdout, out.stderr)
        assert seen == [(DOCUMENT, "text/html"), (SHEET, "text/css")], (label, seen)


def chromium_reference(playwright, browser, height, native_svg=None):
    from PIL import Image, ImageChops
    with fixture() as (port, release, observed, seen):
        page = browser.new_page(viewport={"width": WIDTH, "height": height}, device_scale_factor=1)
        page.goto(f"http://127.0.0.1:{port}{DOCUMENT}", wait_until="domcontentloaded")
        assert observed.wait(4)
        before = page.locator("img").evaluate("(el)=>({complete:el.complete,natural:[el.naturalWidth,el.naturalHeight],rect:[el.offsetLeft,el.offsetTop,el.offsetWidth,el.offsetHeight]})")
        assert before == {"complete": False, "natural": [0, 0], "rect": [0, 1124, 64, 32]}, before
        initial = page.screenshot(animations="disabled")
        release.set()
        page.wait_for_function("document.images[0].complete && document.images[0].naturalWidth === 64")
        after = page.screenshot(animations="disabled")
        assert initial == after
        pixels = Image.open(io.BytesIO(initial)).convert("RGB")
        assert pixels.getpixel((5, 5)) == (210, 29, 125) and pixels.getpixel((74, 5)) == (255, 255, 255)
        assert [p for p, a in seen if p != "/favicon.ico"] == [DOCUMENT, SHEET, IMAGE], seen
        if native_svg:
            art = browser.new_page(viewport={"width": WIDTH, "height": height}, device_scale_factor=1)
            data = base64.b64encode(native_svg.encode()).decode()
            art.goto("data:image/svg+xml;base64," + data)
            rendered = Image.open(io.BytesIO(art.screenshot(animations="disabled"))).convert("RGB")
            assert ImageChops.difference(rendered, pixels).getbbox() is None
            art.close()
        page.close()
        return {"height": height, "initial_png_sha256": sha(initial), "element": before, "after_png_sha256": sha(after),
                "request_paths": [p for p, a in seen], "native_rgb_exact": native_svg is not None}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--native")
    p.add_argument("--chromium")
    p.add_argument("--baseline-only", action="store_true")
    p.add_argument("--output", type=Path)
    a = p.parse_args()
    settled, result = {}, {"source_sha256": sha(HTML), "capture_sha256": capture_hash(HTML, CSS), "native": [], "chromium": []}
    if a.native:
        for h in HEIGHTS:
            if a.baseline_only:
                settled[h] = prior_complete(a.native, h)[0]
                result["native"].append({"height": h, "ordinary_complete": True})
                continue
            cases = {"known_delayed": (JPEG, JPEG, "positive", "complete"),
                     "unpinned_held": (JPEG, None, "silence", "blocked"),
                     "unpinned_positive": (JPEG, None, "positive", "blocked"),
                     "digest_mismatch": (JPEG, JPEG[:13] + bytes((JPEG[13] ^ 1,)) + JPEG[14:], "positive", "blocked"),
                     "valid_unsupported_width": (WRONG_WIDTH_JPEG, WRONG_WIDTH_JPEG, "positive", "unsupported"),
                     "redirect": (JPEG, JPEG, "redirect", "blocked"),
                     "partial": (JPEG, JPEG, "partial", "blocked")}
            for name, (wire, pin, late, outcome) in cases.items():
                svg, states = staged_gate(a.native, h, wire=wire, pin=pin, late=late, expected=outcome)
                if name == "known_delayed":
                    settled[h] = svg
                result["native"].append({"height": h, "case": name, "states_after_pending": states})
            for case in ("visible", "boundary", "eager", "wrong-selection", "altered-source"):
                no_lease(a.native, h, case)
                result["native"].append({"height": h, "case": case, "zero_output_and_no_image_get": True})
    if a.chromium:
        from playwright.sync_api import sync_playwright
        with sync_playwright() as manager:
            browser = manager.chromium.launch(executable_path=a.chromium, headless=True, args=["--no-sandbox", "--disable-background-networking"])
            try:
                for h in HEIGHTS:
                    result["chromium"].append(chromium_reference(manager, browser, h, settled.get(h)))
            finally:
                browser.close()
    encoded = json.dumps(result, indent=2, sort_keys=True) + "\n"
    if a.output:
        a.output.write_text(encoded)
    else:
        print(encoded, end="")


if __name__ == "__main__":
    main()
