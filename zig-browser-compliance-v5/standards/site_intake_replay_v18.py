"""Replay exact previously captured public HTML as a smoke diagnostic, not a spec suite."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess

from wide_css import write_json


def run(exe,data):
    p=subprocess.run([str(exe),"snapshot","--viewport","1280","800"],input=data,
                     capture_output=True,timeout=12,env={"LANG":"C.UTF-8","LC_ALL":"C.UTF-8"})
    if p.returncode:
        reason=re.search(rb"zig-styled-browser:\s*(\w+)",p.stderr)
        if p.returncode<0 or p.stdout or not reason:
            raise ValueError("Unexpected process error or partial native frame")
        return {"status":"rejected","error":reason[1].decode()}
    frame=json.loads(p.stdout)
    if frame.get("schema")!="zig-styled-browser/1" or not isinstance(frame["svg"],str):
        raise ValueError("Native render schema is invalid")
    return {"status":"rendered","actions":len(frame["actions"]),
            "svg_sha256":hashlib.sha256(frame["svg"].encode()).hexdigest()}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for opt in ("observations","inputs","baseline-zig","candidate-zig","output"):
        p.add_argument("--"+opt,type=Path,required=True)
    a=p.parse_args()
    baseline=a.baseline_zig.resolve(strict=True)
    candidate=a.candidate_zig.resolve(strict=True)
    meta=json.loads(a.observations.read_bytes())
    if len(meta["results"])!=10:
        raise ValueError("Expected all ten original smoke captures.")
    if hashlib.sha256(baseline.read_bytes()).hexdigest()!=meta["zig"]["sha256"]:
        raise ValueError("Old native binary differs from the live-site capture.")
    rows=[]
    for info in meta["results"]:
        filename=re.sub(r"[^a-z0-9]+","-",info["name"].lower()).strip("-")+".html"
        body=(a.inputs/filename).read_bytes()
        digest=hashlib.sha256(body).hexdigest()
        if digest!=info["main_html_sha256"] or len(body)!=info["main_html_bytes"]:
            raise ValueError(f"Original HTML changed: {filename}")
        old,new=run(baseline,body),run(candidate,body)
        if old["status"]!=info["zig_desktop"]["status"] or old.get("error")!=info["zig_desktop"].get("error"):
            raise ValueError(f"Original native rejection did not replay: {filename}")
        rows.append({k:info[k] for k in ("name","final_url","main_html_sha256","main_html_bytes")}|{"before":old,"after":new})
    counts={side:dict(Counter(r[side].get("error",r[side]["status"]) for r in rows)) for side in ("before","after")}
    write_json(a.output,{"scope":"Offline exact-byte smoke of ten previously captured pages; no live requests, no app scripts executed, no spec tests.",
      "baseline_sha256":hashlib.sha256(baseline.read_bytes()).hexdigest(),
      "candidate_sha256":hashlib.sha256(candidate.read_bytes()).hexdigest(),"counts":counts,"results":rows})
    print(counts,flush=True)


if __name__=="__main__":
    main()
