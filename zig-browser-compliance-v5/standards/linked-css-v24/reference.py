"""Measure stylesheet application in pinned Chromium over an anonymous local fixture."""
from base64 import b64encode
from hashlib import sha256, sha384, sha512
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import argparse
import json
from threading import Thread
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
BODY=b"#target { color: rgb(1, 2, 3); }\n"
ALTERED=BODY+b"/* one response change */\n"

def digest(h, body):
    return h.__name__.replace("openssl_","")+"-"+b64encode(h(body).digest()).decode()

weak=digest(sha256,BODY)
strong=digest(sha384,BODY)
other=digest(sha384,ALTERED)
strongest=digest(sha512,BODY)
other512=digest(sha512,ALTERED)
CASES=[
    ("sha384-valid",strong,BODY,True),
    ("sha256-valid",weak,BODY,True),
    ("sha512-valid",strongest,BODY,True),
    ("altered-response",strong,ALTERED,False),
    ("good-weaker-first",weak+" "+other,BODY,False),
    ("good-weaker-last",other+" "+weak,BODY,False),
    ("good-peer-first",strong+" "+other,BODY,True),
    ("good-peer-last",other+" "+strong,BODY,True),
    ("good-384-bad-512",strong+" "+other512,BODY,False),
    ("bad-384-good-512",other+" "+strongest,BODY,True),
    ("all-supported-digests-wrong",other+" "+other512,BODY,False),
    ("mixed-whitespace",other+"\t \n"+strong,BODY,True),
    # Characterization, not requirements for the first bounded native lane.
    ("unrecognized-algorithm","sha999-"+strong.split("-",1)[1],BODY,None),
    ("empty-metadata","",BODY,None),
    ("strong-digest-missing",weak+" sha512-",BODY,None),
    ("strong-digest-short",weak+" sha512-AQID",BODY,None),
    ("unpadded-sha256",weak.rstrip("="),BODY,None),
    ("unpadded-sha512",strongest.rstrip("="),BODY,None),
    ("base64url-sha512",strongest.replace("+","-").replace("/","_"),BODY,None),
    ("digest-case-changed",strong.swapcase().replace("SHA384","sha384"),BODY,None),
    ("unknown-option",strong+"?owner-test",BODY,None),
    ("duplicated-strong-digest",strong+" "+strong,BODY,None),
]
LOOKUP={case[0]:case for case in CASES}

def html(meta):
    return (f'<!doctype html><meta charset=utf-8><link rel="stylesheet" href="style.css" integrity="{escape(meta,quote=True)}"><p id="target">Fixture</p>').encode()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",required=True,type=lambda x:Path(x).resolve())
    p.add_argument("--output",required=True,type=Path)
    a=p.parse_args()
    if sha256(a.chromium.read_bytes()).hexdigest()!=PIN:
        raise ValueError("Unexpected Chromium binary")
    hits={}
    class Server(BaseHTTPRequestHandler):
        def log_message(self,*args): pass
        def do_GET(self):
            parts=urlsplit(self.path)
            _,case,kind,*remaining=parts.path.split("/")+[""]
            if remaining!=[""] or parts.query or case not in LOOKUP or kind not in ("fixture","style.css"):
                self.send_error(404); return
            _,sri,css,_=LOOKUP[case]
            raw=css if kind=="style.css" else html(sri)
            hits[(case,kind)]=hits.get((case,kind),0)+1
            self.send_response(200)
            self.send_header("Cache-Control","no-store")
            self.send_header("Content-Type","text/css" if kind=="style.css" else "text/html; charset=utf-8")
            self.send_header("Content-Length",str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
    server=ThreadingHTTPServer(("127.0.0.1",0),Server)
    thread=Thread(target=server.serve_forever,daemon=True)
    thread.start()
    prefix=f"http://127.0.0.1:{server.server_port}"
    rows=[]
    try:
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
                args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
            ctx=browser.new_context(java_script_enabled=False,service_workers="block")
            ctx.route("**/*",lambda r:r.continue_() if r.request.url.startswith(prefix+"/") else r.abort())
            for label,meta,css,expected in CASES:
                page=ctx.new_page()
                assert page.goto(prefix+f"/{label}/fixture",wait_until="load").ok
                observe=page.evaluate("""() => ({ color: getComputedStyle(document.querySelector('#target')).color,
                    cssLinked: !!document.querySelector('link').sheet, bodyPresent: !!document.body })""")
                applied=observe["color"]=="rgb(1, 2, 3)"
                assert applied==observe["cssLinked"] and observe["bodyPresent"]
                assert hits[(label,"style.css")]==1
                if expected is not None and applied!=expected:
                    raise ValueError((label,applied,expected))
                rows.append(dict(id=label,metadata=meta,response_sha256=sha256(css).hexdigest(),
                                 expected=expected,applied=applied,document_body_present=observe["bodyPresent"]))
                page.close()
            ctx.close()
            browser.close()
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps({"scope":"Owned same-origin loopback fixtures, Chromium only. JS off; browser inspection measures computed CSS application. No native implementation result.",
                                   "chromium_sha256":PIN,"cases":rows},indent=2)+"\n")
    print(f"{sum(x['expected'] is not None for x in rows)} semantic assertions; {sum(x['expected'] is None for x in rows)} policy observations.")

if __name__=="__main__":
    main()
