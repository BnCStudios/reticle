"""Test transport precedence with unchanged CSS content and exact WPT references."""
import argparse
from collections import Counter
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import threading
from playwright.sync_api import sync_playwright

from legacy_html_product import PIN, sha
from linked_css_transport_product import CSS, CLEAR, COLOR, main as transport_matrix


def entries():
    for encoding in ("windows-1252", "iso-8859-15"):
        for word in ("café", "maïs", "façade"):
            style = CSS.replace(b".probe", ("." + word).encode())
            style += b".probe{font:16px/24px \"Noto Sans\",sans-serif;}"
            for label in ("windows-1252", "iso-8859-15", "UTF-16BE", "Not-An-Encoding"):
                stale = f'@charset "{label}";'.encode("ascii") + style
                yield encoding, word, stale, "charset=UTF-8", f"supports-{label}", COLOR
                # Existing refusal without an authoritative UTF-8 header.
                # Chromium can apply UTF-8 for legacy UTF-16 labels. Compare
                # but do not expand the admitted fallback to cover that case.
                expectation = COLOR if label == "UTF-16BE" else CLEAR
                yield encoding, word, stale, None, f"fallback-{label}", expectation

    word = "café"
    header = "charset=UTF-8"
    style = CSS.replace(b".probe", ("." + word).encode())
    yield "windows-1252", word, b'@charset "";' + style, header, "fallback-empty-label", COLOR
    yield "windows-1252", word, b'@charset "windows/1252";' + style, header, "fallback-non-token-label", COLOR
    yield "windows-1252", word, b'@charset "' + b"x" * 65 + b'";' + style, header, "fallback-long-label", COLOR
    material = b'@charset "windows-1252";' + style
    yield "windows-1252", word, material, header, "bad-integrity-projected", CLEAR


def wpt_reference(chromium, root):
    base = root / "css/CSS2/syntax"
    pins = {
        "002": ("e3b616171836d3c6f670026286d0e7cc68d2522a689db28ceffd8cd5d8abb12f",
                "d20f404c6e988de6e8559294912054164dadb61856b2979718ccff2566bc9a7e",
                "7df1285cdb93492c1d8043be988bad0fe44ea01f29ba13e26dc02beb4b4044bb"),
        "042": ("907cdb4d49e421bf3adab2a95e27e4ce60de240cb3740b30d268a588dd351d8b",
                "4440571cac64d4fc54115b87de76494671f58b9c3d0403751cd15aee8cd3e31a",
                None),
    }
    files = {}
    for number in ("002", "042"):
        doc = f"at-charset-{number}.xht"
        css = f"support/at-charset-{number}.css"
        headers = Path(str(base / css) + ".headers")
        header = headers.read_bytes() if headers.exists() else None
        mime = header.split(b":", 1)[1].strip().decode("ascii") if header else "text/css"
        html, style = (base / doc).read_bytes(), (base / css).read_bytes()
        assert (sha(html), sha(style), sha(header) if header is not None else None) == pins[number]
        files[number] = (doc, css, html, style, mime, header)
    assert sha(chromium.read_bytes()) == PIN
    cases = {}
    requests, response = [], {}

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path)
            if self.path not in response:
                self.send_error(404)
                return
            data, mime = response[self.path]
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'self' 'unsafe-inline'")
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *_):
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    url = f"http://127.0.0.1:{server.server_port}"
    try:
        with sync_playwright() as pw:
            browser = pw.chromium.launch(executable_path=str(chromium.resolve()), chromium_sandbox=True)
            page = browser.new_page(java_script_enabled=False, service_workers="block")
            for number, (doc, css, html, style, mime, headers) in files.items():
                response.clear()
                requests.clear()
                response["/" + doc] = (html, "application/xhtml+xml")
                response["/" + css] = (style, mime)
                page.route("**/*", lambda r: r.continue_() if r.request.url.startswith(url + "/") and (r.request.url[len(url):]) in response else r.abort())
                page.goto(url + "/" + doc)
                colors = page.evaluate("() => [...document.querySelectorAll('div')].map(e => getComputedStyle(e).color)")
                page.unroute_all()
                assert Counter(requests) == Counter(["/" + doc, "/" + css]), requests
                assert colors == ["rgb(0, 128, 0)"] * 2, (number, colors)
                cases[doc] = {"html_sha256": sha(html), "css_sha256": sha(style), "mime": mime,
                              "css_headers_sha256": sha(headers) if headers else None,
                              "colors": colors, "reference_only": True}
            browser.close()
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
    return cases


if __name__ == "__main__":
    p = argparse.ArgumentParser(add_help=False)
    p.add_argument("--wpt", required=True, type=Path)
    p.add_argument("--wpt-receipt", required=True, type=Path)
    p.add_argument("--chromium", required=True, type=Path)
    a, remaining = p.parse_known_args()
    a.wpt_receipt.write_text(json.dumps(wpt_reference(a.chromium, a.wpt), indent=2) + "\n")
    transport_matrix(source_cases=entries, argv=remaining + ["--chromium", str(a.chromium)])
