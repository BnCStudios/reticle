"""Projected WPT reduced-motion clauses and authored CSS paint checks in both engines."""
from hashlib import sha1, sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
import argparse
import html
import json
import re
import subprocess
import xml.etree.ElementTree as ET
from playwright.sync_api import sync_playwright

REV="87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
HERE="css/mediaqueries/prefers-reduced-motion.html"
CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
COLOR="#123456"

def sha(b): return sha256(b).hexdigest()

def cases(a):
    expected=subprocess.check_output(["git","-C",str(a.git),"rev-parse",REV+":"+HERE],text=True).strip()
    raw=(a.source/HERE).read_bytes()
    assert sha1(b"blob "+str(len(raw)).encode()+b"\0"+raw,usedforsecurity=False).hexdigest()==expected
    found=[(f"wpt-{i+1}",group.decode(),kind==b"unknown", "inline",expected)
           for i,(kind,group) in enumerate(re.findall(rb'query_should_be_(known|unknown)\("([^"]+)"\)',raw))]
    assert len(found)==9
    return found+[
        ("bootstrap-first","(prefers-reduced-motion:no-preference)",False,"inline",None),
        ("link-reduce","(prefers-reduced-motion: reduce)",False,"link",None),
        ("link-default","(prefers-reduced-motion:no-preference)",False,"link",None),
        ("linked-sheet-rule","(prefers-reduced-motion:reduce)",False,"linked-rule",None),
        ("viewport-yes","screen and (min-width:640px) and (prefers-reduced-motion:reduce)",False,"inline",None),
        ("viewport-no","screen and (max-width:639px) and (prefers-reduced-motion:reduce)",False,"inline",None),
        ("comma","print, (prefers-reduced-motion:no-preference)",False,"inline",None),
        ("case","(PREFERS-REDUCED-MOTION:ReDuCe)",False,"inline",None),
        ("range-invalid","(prefers-reduced-motion > reduce)",True,"inline",None),
    ]

def observe():
    p=argparse.ArgumentParser(description=__doc__)
    for v in ("chromium","candidate","baseline","git","source","output"):
        p.add_argument("--"+v,type=lambda s:Path(s).resolve(),required=True)
    a=p.parse_args()
    assert sha(a.chromium.read_bytes())==CHROME
    allowed=cases(a)
    style="button{background:#123456}"
    state={}
    requests=[]
    class Server(BaseHTTPRequestHandler):
        def log_message(self,*_): pass
        def do_GET(self):
            requests.append(self.path)
            if self.path not in state:
                self.send_error(404)
                return
            kind,data=state[self.path]
            self.send_response(200)
            self.send_header("Cache-Control","no-store")
            self.send_header("Content-Type",kind)
            self.send_header("Content-Length",str(len(data)))
            self.end_headers()
            self.wfile.write(data)
    s=ThreadingHTTPServer(("127.0.0.1",0),Server)
    worker=Thread(target=s.serve_forever,kwargs={"poll_interval":0.02},daemon=True)
    worker.start()
    origin=f"http://127.0.0.1:{s.server_port}"
    rows=[]
    try:
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
                args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
            for preference in ("no-preference","reduce"):
                context=browser.new_context(reduced_motion=preference,viewport={"width":640,"height":240},
                                            java_script_enabled=False,service_workers="block")
                context.route("**/*",lambda route:route.continue_() if route.request.url.startswith(origin+"/") else route.abort())
                page=context.new_page()
                for label,clause,invalid,mode,blob in allowed:
                    header=("<style>@media "+clause+"{"+style+"}</style>" if mode=="inline" else
                        '<link rel="stylesheet" href="sheet.css"'+(" media=\""+html.escape(clause,quote=True)+"\"" if mode=="link" else "")+">")
                    css=("@media "+clause+"{"+style+"}" if mode=="linked-rule" else style).encode()
                    fixture=("<!doctype html>"+header+"<button>Check</button>").encode()
                    state.clear()
                    state.update({"/fixture":("text/html; charset=UTF-8",fixture),"/sheet.css":("text/css; charset=UTF-8",css)})
                    assert page.goto(origin+"/fixture",wait_until="load").ok
                    chrome=page.evaluate("c => ({clause:matchMedia(c).matches,applied:getComputedStyle(document.querySelector('button')).backgroundColor==='rgb(18, 52, 86)'})",clause)
                    assert chrome["applied"]==chrome["clause"]
                    requests.clear()
                    native=subprocess.run([str(a.candidate),str(s.server_port),"--viewport","640","240",
                                            "--reduced-motion",preference],capture_output=True,timeout=6)
                    observed=[*requests]
                    if invalid:
                        assert not chrome["applied"] and native.returncode==1 and not native.stdout and b"UnsupportedMedia" in native.stderr
                        applied=False
                    else:
                        assert not native.returncode,(label,preference,native.stderr)
                        svg=ET.fromstring(json.loads(native.stdout)["svg"])
                        applied=any(node.get("fill")==COLOR for node in svg.iter())
                        assert applied==chrome["applied"],(label,preference,chrome,applied)
                        desired=["/fixture"]+(["/sheet.css"] if mode=="linked-rule" or (mode=="link" and applied) else [])
                        assert observed==desired,(label,preference,observed)
                    before=subprocess.run([str(a.baseline),str(s.server_port),"--viewport","640","240"],capture_output=True,timeout=6)
                    rows.append(dict(id=label,preference=preference,clause=clause,mode=mode,wpt_blob=blob,
                        chrome_applied=chrome["applied"],native_applied=applied,invalid=invalid,
                        prior_error=before.stderr.decode().strip(),native_requests=observed))
                context.close()
            browser.close()
    finally:
        s.shutdown()
        s.server_close()
        worker.join()
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps({"scope":"Owned paint checks and WPT clause projections. The upstream JS harness is not executed.",
      "candidate_sha256":sha(a.candidate.read_bytes()),"chromium_sha256":CHROME,"wpt_revision":REV,"rows":rows},indent=2)+"\n")
    print(f"{sum(not r['invalid'] for r in rows)} matching paints; {sum(r['invalid'] for r in rows)} invalid syntax controls.")

if __name__=="__main__":
    observe()
