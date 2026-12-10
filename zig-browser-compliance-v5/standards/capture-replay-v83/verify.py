"""Compare unchanged flat authored pages across the expanded capture profile."""
from argparse import ArgumentParser
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread

from PIL import Image
from playwright.sync_api import sync_playwright


def digest(raw):
    return sha256(raw).hexdigest()


def capture(exe, raw, css, expanded):
    calls = []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            path = self.path
            calls.append(path)
            body, mime = (raw, "text/html") if path == "/fixture" else (css.get(path), "text/css")
            if body is None:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
        thread.start()
        try:
            args = [str(exe), str(server.server_port), "--certify-static", "--fixed-first-frame", "--standards-body-flow",
                    "--viewport", "100", "80", "--document-path", "/fixture", "--capture-origin", "https://fixture.invalid"]
            for path in css:
                args.extend(("--capture-sheet", path))
            if expanded:
                args.append("--expand-captured-css-budget")
            result = subprocess.run(args, capture_output=True, check=False, timeout=20)
            return result, calls
        finally:
            server.shutdown()
            thread.join(timeout=3)


def render_rgb(svg):
    with TemporaryDirectory() as tmp:
        svg_file, png_file = (Path(tmp) / p for p in ("native.svg", "native.png"))
        svg_file.write_text(svg)
        subprocess.run(["inkscape", str(svg_file), "--batch-process", "--export-area-page",
                        "--export-width=100", "--export-height=80", f"--export-filename={png_file}"],
                       capture_output=True, check=True, timeout=15)
        return Image.open(png_file).convert("RGB").tobytes()


def main():
    p = ArgumentParser()
    for arg in ("baseline", "candidate", "chromium", "out"):
        p.add_argument("--"+arg, required=True, type=Path)
    a = p.parse_args()
    css = {f"/style{i:02d}.css": b"div{background:#14568a}" if not i else b"div{background:#267841}"
           for i in range(23)}
    names = list(css)
    rows = []
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True)
        for hrefs in ([names[0], *names], [*names, names[0]]):
            raw = (b'<!doctype html><style>body{margin:0}div{width:30px;height:15px}</style>' +
                   b''.join(f'<link rel="stylesheet" href="{x}">'.encode() for x in hrefs)+b'<div></div>')
            no, old_calls = capture(a.baseline, raw, css, True)
            assert (no.returncode, no.stdout, old_calls) == (1, b"", [])
            disabled, disabled_calls = capture(a.candidate, raw, css, False)
            assert (disabled.returncode, disabled.stdout, disabled_calls) == (1, b"", [])
            yes, yes_calls = capture(a.candidate, raw, css, True)
            assert (yes.returncode, yes.stderr, yes_calls) == (0, b"", ["/fixture", *hrefs])
            context = browser.new_context(offline=True, service_workers="block", java_script_enabled=False,
                                          viewport={"width":100, "height":80})
            def route(r):
                name = r.request.url.removeprefix("https://fixture.invalid")
                if name == "/fixture":
                    r.fulfill(status=200, body=raw, content_type="text/html")
                elif r.request.url.startswith("https://fixture.invalid/") and name in css:
                    r.fulfill(status=200, body=css[name], content_type="text/css")
                else:
                    r.abort()
            context.route("**/*", route)
            page = context.new_page()
            assert page.goto("https://fixture.invalid/fixture").ok
            expected = Image.open(BytesIO(page.screenshot())).convert("RGB").tobytes()
            actual = render_rgb(json.loads(yes.stdout)["svg"])
            assert actual == expected
            rows.append({"html_sha256":digest(raw), "css_sha256":{x:digest(css[x]) for x in names},
                         "rgb_sha256":digest(actual),"requests":yes_calls,"first_pixel_rgb":list(actual[:3])})
            context.close()
        browser.close()
    assert rows[0]["first_pixel_rgb"] != rows[1]["first_pixel_rgb"]
    a.out.write_text(json.dumps({"baseline_sha256":digest(a.baseline.read_bytes()),
                                "candidate_sha256":digest(a.candidate.read_bytes()),
                                "chromium_sha256":digest(a.chromium.read_bytes()),
                                "profiles":rows},indent=2,sort_keys=True)+"\n")


if __name__ == "__main__":
    main()
