"""Test linked CSS UTF-8 signature through the styled HTTP byte entrypoint."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from playwright.sync_api import sync_playwright

from legacy_html_product import CSS, DOCUMENT, STYLESHEET, PIN, FONT, WIDTH, HEIGHT, sha

BOM=b"\xef\xbb\xbf"
STYLES={
    "plain": b"/* Cafe */" + CSS,
    "signature": BOM + b"/* Caf\xc3\xa9 */" + CSS,
    "signature-with-known-preamble": BOM + b'@charset "UTF-8";/* Caf\xc3\xa9 */' + CSS,
    "duplicate-signature": BOM + BOM + CSS,
    "conflicting-preamble": BOM + b'@charset "windows-1252";' + CSS,
    "invalid-utf8": BOM + b"/* Caf\xe9 */" + CSS,
    "normalized-digest-is-not-authorization": BOM + b"/* Caf\xc3\xa9 */" + CSS,
}
POSITIVE={"plain","signature","signature-with-known-preamble"}


def zig(exe, port, args):
    out=subprocess.run([str(exe.resolve()),str(port),"--document-path",DOCUMENT,
                        "--http-html-bytes","--certify-static","--fixed-first-frame","--standards-body-flow",
                        "--font-regular",str(args.font.resolve()),"--viewport",str(WIDTH),str(HEIGHT)],
                       capture_output=True,timeout=8)
    if out.returncode:
        assert out.stdout == b"",out.stdout[:100]
        return {"refusal":out.stderr.decode().strip().splitlines()[-1]}
    return {"raw":out.stdout, "svg":json.loads(out.stdout)["svg"]}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("native","chromium","font","out"):
        p.add_argument("--"+name,required=True,type=Path)
    p.add_argument("--baseline",type=Path)
    p.add_argument("--reference-only",action="store_true")
    a=p.parse_args()
    assert sha(a.chromium.read_bytes())==PIN and sha(a.font.read_bytes())==FONT
    raw, style = b"", CSS
    seen=[]
    class Server(BaseHTTPRequestHandler):
        def do_GET(self):
            seen.append(self.path)
            if self.path == DOCUMENT:
                body, type_ = raw, "text/html"
            elif self.path == STYLESHEET:
                body, type_ = style, "text/css"
            else:
                self.send_error(404); return
            self.send_response(200); self.send_header("Content-Type",type_)
            self.send_header("Content-Length",str(len(body)))
            self.send_header("Content-Security-Policy","default-src 'none'; style-src 'self'")
            self.end_headers(); self.wfile.write(body)
        def log_message(self,*_):
            pass
    srv=ThreadingHTTPServer(("127.0.0.1",0),Server)
    t=threading.Thread(target=srv.serve_forever,daemon=True);t.start()
    rows={}
    try:
        with sync_playwright() as pw:
            b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
                                 args=["--font-render-hinting=none"])
            page=b.new_page(viewport={"width":WIDTH,"height":HEIGHT},java_script_enabled=False,service_workers="block")
            base=f"http://127.0.0.1:{srv.server_port}"
            page.route("**/*",lambda r:r.continue_() if r.request.url in (base+DOCUMENT,base+STYLESHEET) else r.abort())
            for charset in ("utf-8","windows-1252"):
                svg, chrome, old_svg = None,None,None
                for name, style in STYLES.items():
                    key=charset+"/"+name
                    # Real source identity, mirroring the archived Dashboard's
                    # SHA-384 link. An authored negative hashes the projected
                    # CSS instead of the raw body; the fetched bytes stay fixed.
                    wrong_digest = name=="normalized-digest-is-not-authorization"
                    material=style[len(BOM):] if wrong_digest else style
                    digest=base64.b64encode(hashlib.sha384(material).digest()).decode()
                    raw=(f'<!doctype html><html><head><meta charset="{charset}"><link rel=stylesheet href="{STYLESHEET}" '
                         f'integrity="sha384-{digest}"></head><body><div class=probe>Café</div></body></html>').encode(charset)
                    observed_chrome=None
                    if name in POSITIVE:
                        seen.clear();page.goto(base+DOCUMENT)
                        assert seen==[DOCUMENT,STYLESHEET],(key,seen)
                        expected=page.evaluate("()=>[document.characterSet.toLowerCase(),getComputedStyle(document.querySelector('.probe')).backgroundColor]")
                        assert expected==[charset,"rgb(220, 232, 244)"], (key,expected)
                        observed_chrome=sha(page.screenshot())
                        if name=="plain":
                            chrome=observed_chrome
                        else:
                            assert observed_chrome==chrome,key
                    seen.clear()
                    native=zig(a.native,srv.server_port,a)
                    assert seen==[DOCUMENT,STYLESHEET],(key,seen)
                    if not a.reference_only:
                        if name in POSITIVE:
                            assert "svg" in native,(key,native)
                            if name=="plain":
                                svg=native["svg"]
                            else:
                                assert native["svg"]==svg,key
                        else:
                            reason = ("InvalidStylesheetEncoding" if name=="invalid-utf8" else
                                      "StylesheetIntegrityMismatch" if wrong_digest else "UnsupportedStylesheetEncoding")
                            assert native.get("refusal","").endswith(reason), (key,native)
                    previous=None
                    if a.baseline:
                        seen.clear()
                        prev=zig(a.baseline,srv.server_port,a)
                        assert seen==[DOCUMENT,STYLESHEET],(key,seen)
                        previous=prev.get("refusal")
                        if name=="plain":
                            old_svg = prev["svg"]
                            assert old_svg==native["svg"]
                        elif name in POSITIVE:
                            assert previous or prev["svg"]!=old_svg, (key,prev)
                            if not previous:
                                previous="paint differed from the equivalent no-BOM control"
                    rows[key]={
                        "html_sha256":sha(raw),"css_sha256":sha(style),"author_sha384":digest,
                        "chrome_png_sha256":observed_chrome,
                        "native_svg_sha256":sha(native["svg"].encode()) if "svg" in native else None,
                        "native_refusal":native.get("refusal"),"old_refusal":previous,
                    }
            b.close()
    finally:
        srv.shutdown();srv.server_close();t.join()
    a.out.write_text(json.dumps({"candidate_verified":not a.reference_only,"cases":rows},indent=2)+"\n")
    print({key:row["native_refusal"] for key,row in rows.items()})

if __name__=="__main__":
    main()
