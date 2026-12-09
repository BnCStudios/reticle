"""Non-score Chromium comparisons for the native MIME-specific XHTML path."""
import argparse
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread

HERE = Path(__file__).resolve().parent
ROOT = next(p for p in HERE.parents if (p/"zig-browser-compliance-v5").is_dir())
spec = importlib.util.spec_from_file_location("reftest", ROOT/"zig-browser-compliance-v5/standards/wide_css.py")
wpt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wpt)
PROFILE = ["--certify-static", "--standards-body-flow", "--static-xhtml"]
NS = "http://www.w3.org/1999/xhtml"
DTD = '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd">'
CHROME_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
CASES = {
    "doctype_cdata": (DTD, "div{width:64px;height:32px;background:green}", "<div/>"),
    "case_and_named_entity": ('<?xml version="1.0"?>',
        'div{width:40px;height:20px;background:green} DIV{height:50px} [DATA-KEY]{width:300px} [data-key="a&b"]{width:88px}',
        '<div data-key="a&amp;b"/><div/>'),
    "comments_and_siblings": ("", "main{width:130px;padding:4px;background:blue} div{width:44px;height:22px;background:lime}"
        " main>div+div{height:12px;background:red}", "<main><div/><!-- separate siblings --><div/></main><div/>"),
    "numeric_entity": ("", 'div{width:50px;height:20px;background:green}[data-key="x!"]{width:80px}',
        '<div data-key="x&#33;"/><div/>'),
    "literal_tree_not_html_autoclose": (DTD, "div{width:42px;height:18px;background:#ffaaff} section{padding:2px} body>div{background:blue}",
        "<div/><section><div/></section>"),
}
def h(p): return sha256(p.read_bytes()).hexdigest()

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for k in ("native","chromium","rasterizer","output"):
        ap.add_argument("--"+k,type=Path,required=True)
    a=ap.parse_args()
    native=a.native.resolve(strict=True); chrome=a.chromium.resolve(strict=True); raster=a.rasterizer.resolve(strict=True)
    assert h(chrome)==CHROME_SHA
    native_pin=h(native)
    pages={}
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*args): pass
        def do_GET(self):
            body=pages.get(self.path)
            if body is None:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type","application/xhtml+xml; charset=utf-8")
            self.send_header("X-Content-Type-Options","nosniff")
            self.send_header("Content-Security-Policy","default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'")
            self.send_header("Content-Length",str(len(body)))
            self.end_headers()
            self.wfile.write(body)
    server=ThreadingHTTPServer(("127.0.0.1",0),Handler)
    worker=Thread(target=server.serve_forever,daemon=True)
    worker.start()
    rows=[]
    try:
        with TemporaryDirectory(prefix="zig-xhtml-control-") as t:
            for ident,(preamble,styles,markup) in CASES.items():
                raw=(f'{preamble}<html xmlns="{NS}"><head><style><![CDATA[body{{margin:0}}{styles}]]></style></head>'
                     f'<body>{markup}</body></html>').encode()
                route=f"/{ident}.xht"
                pages[route]=raw
                c=wpt.chrome_pixels(chrome,f"http://127.0.0.1:{server.server_port}{route}",Path(t),ident)
                z=wpt.zig_pixels(native,raster,raw,Path(t),ident,native_args=PROFILE)
                result=z if isinstance(z,dict) else wpt.pair_status(c,z,"==")
                rows.append(dict(id=ident,input_sha256=sha256(raw).hexdigest(),result=result))
    finally:
        server.shutdown();server.server_close();worker.join()
    assert h(native)==native_pin
    a.output.write_text(json.dumps(dict(native_sha256=native_pin,chromium_sha256=CHROME_SHA,mime="application/xhtml+xml",
                                         scope="authored controls only, non-score",results=rows),indent=2)+"\n")
    print([(r["id"],r["result"]["status"],r["result"].get("different_pixels",r["result"].get("error"))) for r in rows])
    return int(any(r["result"]["status"]!="pass" for r in rows))

if __name__=="__main__": raise SystemExit(main())
