"""Compare within-engine stylesheet application, not page-paint failure behavior."""
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
import argparse
import json
import subprocess
import xml.etree.ElementTree as ET

from reference import CASES, html

def sha(raw):
    return sha256(raw).hexdigest()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native",type=lambda s:Path(s).resolve(),required=True)
    p.add_argument("--reference",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    browser=json.loads(a.reference.read_bytes())
    observations={row["id"]:row for row in browser["cases"]}
    rows=[]
    for name,meta,body,expected in CASES:
        requested=[]
        class Server(BaseHTTPRequestHandler):
            def log_message(self,*args): pass
            def do_GET(self):
                requested.append(self.path)
                if self.path not in ("/demo/fixture","/demo/style.css"):
                    self.send_error(404);return
                root=self.path.endswith("/fixture")
                payload=html(meta) if root else body
                self.send_response(200)
                self.send_header("Content-Type","text/html; charset=UTF-8" if root else "text/css; charset=UTF-8")
                self.send_header("Content-Length",str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
        with ThreadingHTTPServer(("127.0.0.1",0),Server) as server:
            worker=Thread(target=server.serve_forever,kwargs={"poll_interval":0.02},daemon=True)
            worker.start()
            try:
                proc=subprocess.run([str(a.native),str(server.server_port),"--document-path","/demo/fixture"],capture_output=True,timeout=5)
            finally:
                server.shutdown()
                worker.join()
        if proc.returncode:
            assert proc.returncode==1 and not proc.stdout
            reason=proc.stderr.decode().strip().split(": ",1)[-1]
            assert reason in ("StylesheetIntegrityMismatch","UnsupportedStylesheetPolicy"), (name,reason)
            applied=False
        else:
            frame=json.loads(proc.stdout)
            applied=any(node.get("fill")=="#010203" and node.get("data-kind")=="glyph"
                        for node in ET.fromstring(frame["svg"]).iter())
            assert applied,(name,"accepted but not painted")
            reason=None
        chrome=observations[name]
        assert sha(body)==chrome["response_sha256"] and chrome["metadata"]==meta
        if expected is not None:
            assert applied==chrome["applied"] and requested==["/demo/fixture","/demo/style.css"],(name,reason,requested)
        rows.append({"id":name,"chromium_applied":chrome["applied"],"native_applied":applied,
                     "native_error":reason,"emitted_frame":bool(proc.stdout),"requests":requested,
                     "asserted":expected is not None})
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps({"native_sha256":sha(a.native.read_bytes()),"chromium_sha256":browser["chromium_sha256"],
        "scope":"Owned same-origin CSS. Chromium style application is compared to native paint; strict rejection emits no frame.",
        "asserted":sum(r["asserted"] for r in rows),"rows":rows},indent=2)+"\n")
    print(f"{sum(r['asserted'] for r in rows)} paired application assertions; {sum(not r['asserted'] for r in rows)} policy observations.")

if __name__=="__main__":
    main()
