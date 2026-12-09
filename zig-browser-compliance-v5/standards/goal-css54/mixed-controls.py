"""Authored mixed Noto regular/Bold layout control, not WPT score."""
from __future__ import annotations
import hashlib
import importlib.util
import json
import re
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread

from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
root = HERE.parents[1]
spec = importlib.util.spec_from_file_location("h", HERE/"xhtml-static.py")
h = importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
fonts = Path("/usr/share/fonts/truetype/noto")
REG, BOLD = fonts/"NotoSans-Regular.ttf", fonts/"NotoSans-Bold.ttf"
FONT_PINS = {
    REG: "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
    BOLD: "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
}
STYLE = "body{margin:0}p{margin:0;width:600px;line-height:40px;font-size:20px;color:black}strong{color:green}div{width:10px;height:10px;background:blue}"
MARKUP = '<p id="probe">regular <strong>bold</strong> regular</p><div id="ruler"/>'
MARKER = '<span id="baseline" style="display:inline-block;width:0;height:0"></span>'
WPT_SCOPE = "authored typography control only"


def xml(style, content):
    return (f'<html xmlns="http://www.w3.org/1999/xhtml"><head><style>{style}</style></head>'
            f"<body>{content}</body></html>").encode()


def chromium():
    stock = "@font-face{font-family:Owned;src:url(/regular);font-weight:400}" \
            "@font-face{font-family:Owned;src:url(/bold);font-weight:700}" \
            "body{font-family:Owned;font-kerning:none;font-variant-ligatures:none;text-rendering:geometricPrecision}"
    urls = {
        "/document": ("application/xhtml+xml", xml(STYLE+stock, MARKUP.replace("</p>", MARKER+"</p>"))),
        "/regular": ("font/ttf", REG.read_bytes()),
        "/bold": ("font/ttf", BOLD.read_bytes()),
    }
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            if self.path not in urls:
                self.send_error(404)
                return
            mime, data = urls[self.path]
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; font-src 'self'")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    t = Thread(target=server.serve_forever, daemon=True)
    t.start()
    origin = f"http://127.0.0.1:{server.server_port}"
    requested = set()
    def route(r):
        url = r.request.url
        if r.request.method == "GET" and url in {origin+p for p in urls}:
            requested.add(url.removeprefix(origin))
            r.continue_()
        else:
            r.abort()
    try:
        with sync_playwright() as pw:
            b = pw.chromium.launch(executable_path=str(h.m.CHROME), headless=True, chromium_sandbox=True,
                                 args=["--disable-background-networking",
                                       "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
            ctx = b.new_context(viewport={"width": 800, "height": 600}, service_workers="block")
            ctx.route("**/*", route)
            page = ctx.new_page()
            page.goto(origin + "/document", wait_until="load")
            result = page.evaluate("""async () => {
                await document.fonts.ready;
                const p = document.getElementById("probe");
                const it = document.createTreeWalker(p, NodeFilter.SHOW_TEXT);
                const positions = [];
                while (it.nextNode()) {
                    const text = it.currentNode;
                    for (let i = 0; i < text.length; i++) {
                        if (text.data[i] === " ") continue;
                        const r = new Range();
                        r.setStart(text,i); r.setEnd(text,i+1);
                        positions.push({glyph:text.data[i], x:r.getBoundingClientRect().x,
                                        weight:Number(getComputedStyle(text.parentElement).fontWeight)});
                    }
                }
                return {positions, baseline: document.getElementById("baseline").getBoundingClientRect().top,
                        ruler: document.getElementById("ruler").getBoundingClientRect().top};
            }""")
            ctx.close()
            b.close()
    finally:
        server.shutdown()
        server.server_close()
        t.join()
    if requested != set(urls):
        raise ValueError(requested)
    return result


def run(binary, out):
    for file, pin in FONT_PINS.items():
        assert hashlib.sha256(file.read_bytes()).hexdigest() == pin
    flags = [str(binary), "snapshot", "--viewport", "800", "600", "--certify-static",
             "--standards-body-flow", "--static-xhtml", "--font-regular", str(REG)]
    raw = xml(STYLE, MARKUP)
    native = subprocess.run(flags + ["--font-bold", str(BOLD)], input=raw, capture_output=True, check=True)
    denied = subprocess.run(flags, input=raw, capture_output=True)
    assert denied.returncode and not denied.stdout and b"UnsupportedFontFamilyMetrics" in denied.stderr
    mixed_size = subprocess.run(flags+["--font-bold", str(BOLD)],
                                input=xml(STYLE+"strong{font-size:30px}", MARKUP), capture_output=True)
    assert mixed_size.returncode and not mixed_size.stdout and b"UnsupportedMixedFontRun" in mixed_size.stderr
    svg = json.loads(native.stdout)["svg"]
    matches = re.findall(r'href="#nt([12])-(\d+)" transform="translate\(([0-9.]+) ([0-9.]+)\)', svg)
    observed = [{"weight":400 if int(face)==1 else 700, "glyph":chr(int(letter)), "x":float(x), "baseline":float(y)}
                for face, letter, x, y in matches]
    ref = chromium()
    assert len(observed) == len(ref["positions"]) == 18
    worst_delta = 0.
    for a, b in zip(observed, ref["positions"], strict=True):
        assert a["glyph"] == b["glyph"] and a["weight"] == b["weight"]
        worst_delta = max(worst_delta, abs(a["x"]-b["x"]))
    assert worst_delta <= 1/64+0.00001, worst_delta
    assert abs(observed[0]["baseline"]-ref["baseline"]) <= 1
    assert all(a["baseline"] == observed[0]["baseline"] for a in observed)
    assert re.search(r'<rect [^>]*y="40(?:\.0+)?"[^>]*fill="#0000ff"', svg) and ref["ruler"] == 40
    report = {"scope":WPT_SCOPE, "native_sha256":h.m.digest(binary), "chromium_sha256":h.m.helper.CHROME_SHA,
              "host_faces":{f.name:s for f,s in FONT_PINS.items()}, "native":observed, "chromium":ref,
              "max_x_delta_css_px":worst_delta, "line_height_css_px_each":40, "reference_subpixel_metrics":"text-rendering:geometricPrecision",
              "atomic_refusal_without_bold":True, "atomic_refusal_on_unproved_mixed_size":True}
    out.write_text(json.dumps(report, indent=2)+"\n")
    print("max delta",worst_delta,"baseline",(observed[0]["baseline"],ref["baseline"]))


if __name__ == "__main__":
    import sys
    run(Path(sys.argv[1]).resolve(strict=True), Path(sys.argv[2]))
