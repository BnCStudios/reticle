"""Document-ingress tests using fixed innocuous source, pinned Chromium, and old/new native CLIs."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from wide_css import CHROMIUM, write_json
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
from chromium_gate import chromium_identity
from chrome_output import parse_pre

BUDGET = 1024*1024
TESTS = [4096, 65537, 610000, BUDGET, BUDGET+1]
VIEW = (450,240)
PREFIX = b"<!doctype html><!--"
SUFFIX = (b"--><style>button{display:block;box-sizing:border-box;width:180px;height:44px;"
          b"background:#245870;color:white}</style>"
          b"<button id=proof>Confirm tail</button>")


def case_body(size):
    filler=size-len(PREFIX)-len(SUFFIX)
    return PREFIX + "☕".encode()*(filler//3) + b" "*(filler%3) + SUFFIX


def chrome(exe, source):
    harness=b"""<style>body{margin:16px}</style><pre id="render-proof"></pre>
    <script>const btn=document.getElementById('proof'),r=btn.getBoundingClientRect();
    document.getElementById('render-proof').textContent=JSON.stringify({name:btn.textContent,
      rect:{x:r.x,y:r.y,width:r.width,height:r.height},background:getComputedStyle(btn).backgroundColor});
    </script>"""
    with tempfile.TemporaryDirectory() as folder:
        temp=Path(folder)
        path=temp/"document-budget.html"
        path.write_bytes(source+harness)
        run=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
            "--no-first-run","--disable-sync",f"--user-data-dir={temp/'profile'}",path.as_uri()],
            capture_output=True,encoding="utf-8",timeout=30,check=True)
        return json.loads(parse_pre(run.stdout,"render-proof"))


def native(exe, source):
    result=subprocess.run([str(exe),"snapshot","--viewport",str(VIEW[0]),str(VIEW[1])],
                          input=source,capture_output=True,timeout=12)
    if result.returncode!=0:
        if result.returncode<0 or result.stdout:
            raise ValueError("Crashed process or partial frame")
        return {"status":"rejected","error":result.stderr.decode().split(":")[-1].strip()}
    frame=json.loads(result.stdout)
    controls=frame["actions"]
    if len(controls)!=1:
        raise ValueError("Tail control missing or duplicated")
    svg=ET.fromstring(frame["svg"])
    paint=[r for r in svg.findall("{http://www.w3.org/2000/svg}rect") if r.get("fill")=="#245870"]
    if len(paint)!=1:
        raise ValueError("Tail control paint missing or duplicated")
    actual={k:float(paint[0].get(k)) for k in ("x","y","width","height")}
    if actual!=controls[0]["rect"]:
        raise ValueError("Action surface and paint disagree")
    return {"status":"rendered","name":controls[0]["name"],"rect":controls[0]["rect"],"background":"rgb(36, 88, 112)"}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("chromium","old-zig","new-zig","output"):
        p.add_argument("--"+name,type=Path,required=True)
    a=p.parse_args()
    browser,version,digest=chromium_identity(a.chromium,CHROMIUM)
    old,new=a.old_zig.resolve(strict=True),a.new_zig.resolve(strict=True)
    expected={"name":"Confirm tail","rect":{"x":16,"y":16,"width":180,"height":44},"background":"rgb(36, 88, 112)"}
    rows=[]
    for n in TESTS:
        body=case_body(n)
        assert len(body)==n
        observed=chrome(browser,body)
        previous,current=native(old,body),native(new,body)
        want_before={"status":"rendered",**expected} if n<=65536 else {"status":"rejected","error":"InputLimit" if n==65537 else "StreamTooLong"}
        want_now={"status":"rendered",**expected} if n<=BUDGET else {"status":"rejected","error":"InputLimit"}
        row={"input_bytes":n,"fixture_sha256":hashlib.sha256(body).hexdigest(),"chromium":observed,
             "previous":previous,"current":current,"match":observed==expected and previous==want_before and current==want_now}
        rows.append(row)
    write_json(a.output,{"scope":"Authored document input boundary, actual browser-rendered tail; not WPT, not live-site compliance.",
             "browser":{"version":version,"sha256":digest},
             "previous_sha256":hashlib.sha256(old.read_bytes()).hexdigest(),
             "candidate_sha256":hashlib.sha256(new.read_bytes()).hexdigest(),
             "bytes_limit":BUDGET,"passed":sum(r["match"] for r in rows),"cases":rows})
    print(json.dumps(rows),flush=True)
    return int(not all(r["match"] for r in rows))


if __name__=="__main__":
    raise SystemExit(main())
