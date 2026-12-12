"""Compare stylesheet-local @import encodings in supported captured HTTP input."""
import argparse
import base64
from collections import Counter
from dataclasses import dataclass
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import threading
from xml.etree import ElementTree as ET

from playwright.sync_api import sync_playwright

from legacy_html_product import CSS, DOCUMENT, PIN, FONT, WIDTH, HEIGHT, SVG, sha

ROOT, CHILD, LEAF = "/css/root.css", "/css/nested/child.css", "/css/nested/leaf.css"
ORIGIN = "https://fixture.example"
BOM = b"\xef\xbb\xbf"
PREAMBLE = b'@charset "UTF-8";'
COLOR, CLEAR = "rgb(220, 232, 244)", "rgba(0, 0, 0, 0)"


def include(path):
    return f'@import "{path}";'.encode("ascii")


@dataclass(frozen=True)
class Case:
    name: str
    css: dict[str, bytes]
    chrome_color: str
    wave382_refusal: str | None
    candidate_refusal: str | None
    unlisted: str | None = None
    bad_integrity: bool = False


def cases(word):
    selector = CSS.replace(b".probe", ("." + word).encode())
    support = b".probe{font:16px/24px \"Noto Sans\",sans-serif;}"
    css_failure = "UnsupportedStylesheetEncoding"
    for marker, prefix in (("preamble", PREAMBLE), ("signature", BOM), ("both", BOM + PREAMBLE)):
        for place in ("root-chain", "root-direct", "child"):
            if place == "root-chain":
                routes = {ROOT: prefix + include("nested/child.css"), CHILD: include("leaf.css"),
                          LEAF: selector + support}
            elif place == "root-direct":
                routes = {ROOT: prefix + include("nested/child.css"), CHILD: selector + support}
            else:
                routes = {ROOT: include("nested/child.css"), CHILD: prefix + include("leaf.css"),
                          LEAF: selector + support}
            yield Case(f"{place}-{marker}", routes, COLOR, css_failure, None)
    yield Case("explicit-leaf-already-works", {
        ROOT: include("nested/child.css"), CHILD: include("leaf.css"),
        LEAF: PREAMBLE + selector + support,
    }, COLOR, None, None)
    yield Case("no-encoding-proof", {
        ROOT: include("nested/child.css"), CHILD: include("leaf.css"), LEAF: selector + support,
    }, CLEAR, css_failure, css_failure)
    yield Case("sibling-proof-does-not-leak", {
        ROOT: include("nested/child.css") + include("nested/leaf.css"),
        CHILD: BOM + support, LEAF: selector,
    }, CLEAR, css_failure, css_failure)
    yield Case("no-route-grant", {
        ROOT: BOM + include("nested/child.css"), CHILD: selector + support,
    }, COLOR, "UnlistedCaptureStylesheet", "UnlistedCaptureStylesheet", unlisted=CHILD)
    yield Case("raw-integrity-required", {
        ROOT: BOM + include("nested/child.css"), CHILD: selector + support,
    }, CLEAR, "StylesheetIntegrityMismatch", "StylesheetIntegrityMismatch", bad_integrity=True)
    yield Case("legacy-child-declaration-still-refused", {
        ROOT: PREAMBLE + include("nested/child.css"),
        CHILD: b'@charset "windows-1252";' + selector + support,
    }, CLEAR, css_failure, css_failure)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("native", "chromium", "font", "out"):
        p.add_argument("--" + key, type=Path, required=True)
    p.add_argument("--reference-only", action="store_true")
    a = p.parse_args()
    assert sha(a.chromium.read_bytes()) == PIN and sha(a.font.read_bytes()) == FONT
    requests, responses = [], {}

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path)
            if self.path not in responses:
                self.send_error(404)
                return
            body, mime = responses[self.path]
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'self'")
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    report = {}
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    base = f"http://127.0.0.1:{server.server_port}"
    try:
        with sync_playwright() as pw:
            browser = pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True)
            page = browser.new_page(viewport={"width": WIDTH, "height": HEIGHT},
                                    java_script_enabled=False, service_workers="block")
            page.route("**/*", lambda r: r.continue_() if r.request.url.startswith(base + "/") and
                       r.request.url[len(base):] in responses else r.abort())
            for encoding in ("windows-1252", "iso-8859-15"):
                for word in ("café", "maïs", "façade"):
                    for case in cases(word):
                        key = f"{encoding}/{word}/{case.name}"
                        root = case.css[ROOT]
                        material = root[len(BOM):] if case.bad_integrity else root
                        sri = base64.b64encode(hashlib.sha384(material).digest()).decode()
                        html = (f"<!doctype html><html><head><meta charset={encoding}>"
                                f'<link rel=stylesheet href="{ROOT}" integrity="sha384-{sri}">'
                                f'</head><body><div class="probe {word}">{word}</div></body></html>').encode(encoding)
                        responses.clear()
                        responses.update({path: (body, "text/css") for path, body in case.css.items()})
                        responses[DOCUMENT] = (html, "text/html")
                        requests.clear()
                        page.goto(base + DOCUMENT)
                        chrome = page.evaluate("""() => {
                            const e = document.querySelector('.probe'), r = e.getBoundingClientRect();
                            return [document.characterSet.toLowerCase(),getComputedStyle(e).backgroundColor,
                                    [r.x,r.y,r.width,r.height]];
                        }""")
                        assert chrome[:2] == [encoding, case.chrome_color], (key, chrome)
                        chrome_requests = [DOCUMENT, ROOT] if case.bad_integrity else [DOCUMENT, *case.css]
                        assert Counter(requests) == Counter(chrome_requests), (key, requests)
                        chrome_sha = sha(page.screenshot())
                        args = [str(a.native.resolve()), str(server.server_port), "--document-path", DOCUMENT,
                                "--http-html-bytes", "--certify-static", "--standards-body-flow",
                                "--recover-static-html", "--capture-css-imports", "--capture-origin", ORIGIN,
                                "--font-regular", str(a.font.resolve()), "--viewport", str(WIDTH), str(HEIGHT)]
                        for path in case.css:
                            if path != case.unlisted:
                                args.extend(["--capture-sheet", path])
                        requests.clear()
                        run = subprocess.run(args, capture_output=True, timeout=8)
                        refusal = run.stderr.decode().strip().splitlines()[-1] if run.returncode else None
                        expected = case.wave382_refusal if a.reference_only else case.candidate_refusal
                        if expected:
                            assert not run.stdout and refusal and refusal.endswith(expected), (key, refusal, run.stdout[:50])
                        else:
                            assert not refusal, (key, refusal)
                        native_requests = [DOCUMENT, ROOT] if (case.unlisted or case.bad_integrity) else [DOCUMENT, *case.css]
                        assert requests == native_requests, (key, requests)
                        native_sha = None
                        if not refusal:
                            frame = json.loads(run.stdout)
                            assert frame["certificate"]["document_sha256"] == sha(html.decode(encoding).encode())
                            rect = [e for e in ET.fromstring(frame["svg"]).iter(SVG + "rect") if e.get("fill") == "#dce8f4"]
                            assert len(rect) == 1, (key, frame["svg"][:300])
                            assert [float(rect[0].get(k)) for k in ("x","y","width","height")] == chrome[2], (key, rect[0].attrib, chrome)
                            native_sha = sha(frame["svg"].encode())
                        report[key] = {"html_sha256": sha(html), "root_sri_sha384": sri,
                                       "raw_css_sha256": {path: sha(body) for path, body in case.css.items()},
                                       "chrome": chrome, "chrome_png_sha256": chrome_sha,
                                       "native_refusal": refusal, "native_svg_sha256": native_sha,
                                       "requests": list(requests)}
            browser.close()
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
    a.out.write_text(json.dumps({"reference_only": a.reference_only, "cases": report}, indent=2) + "\n")
    print(f"{len(report)} cases, reference-only={a.reference_only}")


if __name__ == "__main__":
    main()
