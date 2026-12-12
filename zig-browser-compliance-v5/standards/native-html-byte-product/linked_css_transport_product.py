"""Exercise a checked CSS UTF-8 HTTP declaration independently of HTML charset."""
import argparse
import base64
import hashlib
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import threading
from xml.etree import ElementTree as ET
from playwright.sync_api import sync_playwright

from legacy_html_product import CSS, DOCUMENT, STYLESHEET, PIN, FONT, WIDTH, HEIGHT, SVG, sha
from linked_css_bom_product import zig

COLOR = "rgb(220, 232, 244)"
CLEAR = "rgba(0, 0, 0, 0)"
DECLARATIONS = ("charset=UTF-8", 'CHARSET= "uTf-8"', "Charset=uTF-8")


def entries():
    for encoding in ("windows-1252", "iso-8859-15"):
        for word in ("café", "maïs", "façade"):
            css = CSS.replace(b".probe", ("." + word).encode())
            css = css + b".probe{font:16px/24px \"Noto Sans\",sans-serif;}"
            for declaration in DECLARATIONS:
                yield encoding, word, css, declaration, "supports", COLOR
            yield encoding, word, css, None, "fallback", CLEAR
            yield encoding, word, css, 'CHARSET = "UTF-8"', "fallback", CLEAR
            yield encoding, word, b"@charset \"UTF-8\";" + css, None, "preamble-control", COLOR
    yield "windows-1252", "café", CSS, DECLARATIONS[0], "bad-integrity", CLEAR
    yield "windows-1252", "café", CSS, "charset=windows-1252", "unsupported-authority", CLEAR
    yield "windows-1252", "café", b"/* \xe9 */" + CSS, DECLARATIONS[0], "malformed-utf8", CLEAR


def main(source_cases=entries, argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("native", "chromium", "font", "out"):
        p.add_argument("--" + name, required=True, type=Path)
    p.add_argument("--reference-only", action="store_true")
    a = p.parse_args(argv)
    assert sha(a.chromium.read_bytes()) == PIN and sha(a.font.read_bytes()) == FONT
    seen, html, style, style_mime = [], b"", b"", ""

    class Server(BaseHTTPRequestHandler):
        def do_GET(self):
            seen.append(self.path)
            if self.path == DOCUMENT:
                body, mime = html, "text/html"
            elif self.path == STYLESHEET:
                body, mime = style, style_mime
            else:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'self'")
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Server)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    results = {}
    failures = {
        "fallback": "UnsupportedStylesheetEncoding",
        "bad-integrity": "StylesheetIntegrityMismatch",
        "bad-integrity-projected": "StylesheetIntegrityMismatch",
        "unsupported-authority": "UnsupportedStylesheetEncoding",
        "malformed-utf8": "InvalidStylesheetEncoding",
    }
    try:
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(executable_path=str(a.chromium.resolve()),
                                                   chromium_sandbox=True, args=["--font-render-hinting=none"])
            page = browser.new_page(viewport={"width": WIDTH, "height": HEIGHT},
                                    java_script_enabled=False, service_workers="block")
            base = f"http://127.0.0.1:{server.server_port}"
            page.route("**/*", lambda r: r.continue_() if r.request.url in (base+DOCUMENT, base+STYLESHEET) else r.abort())
            for encoding, word, style, declaration, kind, expected in source_cases():
                key = f"{encoding}/{word}/{kind}/{declaration or 'bare'}"
                style_mime = "text/css" + (f"; {declaration}" if declaration else "")
                material = style + b" " if kind == "bad-integrity" else style
                if kind == "bad-integrity-projected":
                    material = style.split(b'";', 1)[1]
                sri = base64.b64encode(hashlib.sha384(material).digest()).decode()
                html = (f"<!doctype html><html><head><meta charset={encoding}>"
                        f'<link rel=stylesheet href="{STYLESHEET}" integrity="sha384-{sri}">'
                        f'</head><body><div class="probe {word}">{word}</div></body></html>').encode(encoding)
                seen.clear()
                page.goto(base + DOCUMENT)
                assert seen == [DOCUMENT, STYLESHEET], (key, seen)
                actual = page.evaluate("""() => {
                    const el = document.querySelector('.probe');
                    const r = el.getBoundingClientRect();
                    return [document.characterSet.toLowerCase(), getComputedStyle(el).backgroundColor,
                            [r.x,r.y,r.width,r.height]];
                }""")
                chrome, chrome_rect = actual[1], actual[2]
                assert actual[0] == encoding, (key, actual)
                if kind not in ("unsupported-authority", "malformed-utf8"):
                    assert chrome == expected, (key, actual)
                seen.clear()
                native = zig(a.native, server.server_port, a)
                assert seen == [DOCUMENT, STYLESHEET], (key, seen)
                refusal = native.get("refusal")
                if a.reference_only and kind.startswith("supports"):
                    assert refusal and refusal.endswith("UnsupportedStylesheetEncoding"), (key, refusal)
                elif kind in failures or kind.startswith("fallback-"):
                    assert refusal and refusal.endswith(failures.get(kind, "UnsupportedStylesheetEncoding")), (key, refusal)
                else:
                    assert not refusal, (key, refusal)
                    frame = json.loads(native["raw"])
                    assert frame["certificate"]["document_sha256"] == sha(html.decode(encoding).encode())
                    assert not frame["actions"], key
                    rect = [n for n in ET.fromstring(native["svg"]).iter(SVG + "rect") if n.get("fill") == "#dce8f4"]
                    assert len(rect) == 1, (key, native)
                    assert [float(rect[0].get(x)) for x in ("x","y","width","height")] == chrome_rect
                results[key] = {"html_sha256": sha(html), "raw_css_sha256": sha(style), "sri_sha384": sri,
                                "content_type": style_mime, "chrome_background": chrome, "chrome_rect": chrome_rect,
                                "chrome_screenshot_sha256": sha(page.screenshot()),
                                "native_refusal": refusal,
                                "native_svg_sha256": sha(native["svg"].encode()) if not refusal else None}
            browser.close()
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
    a.out.write_text(json.dumps(dict(candidate_verified=not a.reference_only, cases=results), indent=2) + "\n")
    print(f"{len(results)} cases; reference-only={a.reference_only}")


if __name__ == "__main__":
    main()
