"""Compare all opaque CSS named colors using pinned WPT data and live Chromium."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
from chromium_gate import chromium_identity
from chrome_output import parse_pre

PIN="ffbb15d445a6d1f3ec7b065aeea23b8cf6d5f0ecca62bc9c836bfd7365de87d5"


def colors(file):
    data=file.read_bytes()
    if hashlib.sha256(data).hexdigest()!=PIN:
        raise ValueError("Wrong pinned WPT data")
    values={}
    for name,r,g,b in re.findall(r'\["([A-Za-z]+)", "rgb\((\d+), (\d+), (\d+)\)"',data.decode("utf-8")):
        name=name.lower()
        if name=="currentcolor":
            continue
        rgb=tuple(map(int,(r,g,b)))
        if values.setdefault(name,rgb)!=rgb:
            raise ValueError("Conflicting color")
    if len(values)!=147:
        raise ValueError("Incomplete opaque WPT table")
    # CSS Color 4 §6.1: this exact WPT file omits rebeccapurple.
    values["rebeccapurple"]=(102,51,153)
    return {spelling:rgb for name,rgb in sorted(values.items()) for spelling in (name,name.upper())}


def browser(exe,names):
    script='''<style>body{color:rgb(1,2,3)}</style><p id="test">Probe</p><pre id="result"></pre>
    <script>const p=document.getElementById("test");const names='''+json.dumps(list(names))+''';
    document.getElementById("result").textContent=JSON.stringify(names.map(name=>{
        p.style.color=""; p.style.color=name; return [name,getComputedStyle(p).color]
    }));</script>'''
    with TemporaryDirectory(prefix="zig-css-colors-") as temp:
        root=Path(temp)
        page=root/"fixture.html"
        page.write_text(script)
        out=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking","--no-first-run",
                            f"--user-data-dir={root/'profile'}",page.as_uri()],capture_output=True,text=True,check=True,timeout=30)
    rows=json.loads(parse_pre(out.stdout,"result"))
    if [row[0] for row in rows]!=list(names):
        raise ValueError("Missing or reordered Chromium output")
    return {name:tuple(map(int,re.findall(r"\d+",rgb))) for name,rgb in rows}


def native(exe,name,wanted):
    source=f"<style>p{{color:{name}}}</style><p>Probe</p>"
    p=subprocess.run([str(exe),"snapshot"],input=source,capture_output=True,text=True,timeout=5)
    if p.returncode==1 and not p.stdout and "UnsupportedValue" in p.stderr:
        return {"status":"unsupported"}
    p.check_returncode()
    row,=json.loads(p.stdout)["boxes"]
    actual=tuple(row["box"]["color"][k] for k in "rgb")
    return {"status":"pass" if actual==wanted else "mismatch","rgb":actual}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for opt in ("wpt-data","before","after","chromium","output"):
        p.add_argument("--"+opt,type=Path,required=True)
    a=p.parse_args()
    values=colors(a.wpt_data)
    exe,version,sha=chromium_identity(a.chromium,"158.0.8127.107")
    chrome=browser(exe,values)
    before,after=a.before.resolve(strict=True),a.after.resolve(strict=True)
    def row(entry):
        name,wanted=entry
        return {"name":name,"expected":wanted,"chromium":chrome[name],
                "before":native(before,name,wanted),"after":native(after,name,wanted)}
    with ThreadPoolExecutor(max_workers=4) as pool:
        rows=list(pool.map(row,values.items()))
    counts={k:dict(Counter(x[k]["status"] for x in rows)) for k in ("before","after")}
    output={"scope":"Derived native RGB and live Chrome CSSOM checks; not official WPT execution; alpha/contextual colors excluded.",
            "wpt_file_sha256":PIN,"chromium":{"version":version,"sha256":sha,"matches":sum(r["expected"]==r["chromium"] for r in rows)},
            "counts":counts,"unique_opaque_names":148,"cases":rows}
    a.output.write_text(json.dumps(output,indent=2)+"\n")
    print(counts,output["chromium"]["matches"])
    return int(counts["after"].get("pass")!=len(rows) or output["chromium"]["matches"]!=len(rows))

if __name__=="__main__":
    raise SystemExit(main())
