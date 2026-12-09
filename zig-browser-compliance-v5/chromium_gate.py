"""Strict Chromium fixture parity; no alternate oracle can satisfy this gate."""
from __future__ import annotations
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from css_reference import Output, browser_reference, fixtures, native_visible
from js_semantics import cases, run_zig
import html_chromium
from run import BINARIES, ROOT

PAGE_SCRIPT = """
const encode = v => {
  const kind = typeof v;
  if (v === null) return {kind: 'null'};
  if (v === undefined) return {kind};
  if (kind === 'number') {
    if (Object.is(v, -0)) return {kind, special: '-0'};
    if (!Number.isFinite(v)) return {kind, special: String(v)};
  }
  if (kind !== 'number' && kind !== 'boolean' && kind !== 'string')
    throw new TypeError('unexpected result type');
  return {kind, value: v};
};
const result = cases.map(([id,source]) => {
  const frame = document.createElement('iframe');
  document.body.append(frame);
  try {
    const v = frame.contentWindow.eval(source);
    return {id, ok:true, value:encode(v)};
  } catch (e) {
    return {id, ok:false, error:String(e.name)};
  } finally {
    frame.remove();
  }
});
document.getElementById('css-result').textContent = JSON.stringify(result);
"""

def browser_js_page(inventory):
    # Only immutable in-tree fixture source reaches the browser. Escape '<'
    # before embedding JSON in script data, including hypothetical end tags.
    data = json.dumps([(key, source) for key, _, source in inventory], ensure_ascii=True).replace("<", "\\u003c")
    return ("<!doctype html><meta charset=utf-8><body><pre id=css-result></pre><script>"
            + "const cases=" + data + ";\n" + PAGE_SCRIPT + "</script>")

def chromium_identity(path, expected_version=None):
    executable=Path(path).resolve(strict=True)
    if not executable.is_file():
        raise ValueError("Chromium path is not an executable file")
    proc=subprocess.run([str(executable),"--version"],capture_output=True,check=True,encoding="utf-8",timeout=10)
    text=proc.stdout.strip()
    version=re.fullmatch(r"(?:Chromium|Google Chrome(?: for Testing)?|Chrome Headless Shell|HeadlessChrome) (\d+\.\d+\.\d+\.\d+)(?: [^\r\n]+)?",text)
    if not version:
        raise ValueError("The executable did not identify as Chromium or Chrome")
    if expected_version and version[1]!=expected_version:
        raise ValueError(f"Expected Chromium version {expected_version}, found {version[1]}")
    return executable, version[1], hashlib.sha256(executable.read_bytes()).hexdigest()

def reference_js(executable, inventory):
    with TemporaryDirectory(prefix="chromium-zig-js-") as tmp:
        root=Path(tmp)
        page=root/"trusted-fixture.html"
        page.write_text(browser_js_page(inventory),encoding="utf-8")
        # Normal sandbox left enabled. No arbitrary navigation or remote input.
        proc=subprocess.run([str(executable),"--headless","--dump-dom","--disable-background-networking",
                             "--no-first-run","--no-default-browser-check","--disable-sync",
                             f"--user-data-dir={root/'profile'}",page.as_uri()],
                            capture_output=True,encoding="utf-8",timeout=60,check=True)
    parser=Output()
    parser.feed(proc.stdout)
    return parse_js_rows(parser.data,inventory)

def parse_js_rows(data,inventory):
    rows=json.loads(data)
    if not isinstance(rows,list) or len(rows)!=len(inventory):
        raise ValueError("Incomplete Chromium JS output")
    for row,(key,_,_) in zip(rows,inventory,strict=True):
        if not isinstance(row,dict) or row.get("id")!=key or type(row.get("ok")) is not bool:
            raise ValueError("Invalid Chromium JS row identity or result")
        if row["ok"] and not valid_value(row.get("value")):
            raise ValueError("Invalid Chromium JS value")
        if not row["ok"] and not isinstance(row.get("error"),str):
            raise ValueError("Chromium JS rejection is missing error type")
    return rows

def valid_value(value):
    if not isinstance(value,dict):
        return False
    kind=value.get("kind")
    if kind in ("undefined","null"):
        return set(value)=={"kind"}
    if kind=="number":
        if set(value)=={"kind","special"}:
            return value["special"] in ("-0","Infinity","-Infinity","NaN")
        return set(value)=={"kind","value"} and type(value["value"]) in (int,float) and abs(value["value"])<=1.7976931348623157e308
    if kind in ("string","boolean"):
        return set(value)=={"kind","value"} and type(value["value"]) is {"string":str,"boolean":bool}[kind]
    return False

def not_run(items,lane,reason):
    return [{"id":key,"feature":feature,"lane":lane,"status":"not_run","reason":reason[:400]}
            for key,feature in items]

FAILURES=(OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError)

def run(launcher,expected_version,zig_js,zig_css,zig_html):
    js=cases()
    css=fixtures()
    jkeys=[(key,feature) for key,feature,_ in js]
    ckeys=[(c.id,c.feature) for c in css]
    hkeys=[(id,feature) for id,feature,_ in html_chromium.cases()]
    identity=None
    try:
        if not launcher:
            raise FileNotFoundError("No runnable Chromium launcher was found on this computer.")
        exe,version,digest=chromium_identity(launcher,expected_version)
        identity={"version":version,"launcher_sha256":digest}
    except FAILURES as exc:
        reason=str(exc)
        if isinstance(exc,FileNotFoundError) and launcher:
            reason="The Chromium launcher is missing or points to an unavailable executable."
        return identity,not_run(jkeys,"javascript",reason)+not_run(ckeys,"css",reason)+not_run(hkeys,"html",reason)
    try:
        refs=reference_js(exe,js)
        js_out=[]
        for (id,feature,source),reference in zip(js,refs,strict=True):
            actual=run_zig(str(zig_js),source)
            state="not_run" if actual.get("available") is False else ("pass" if reference.get("ok") and actual==reference["value"] else "fail")
            js_out.append({"id":id,"feature":feature,"lane":"javascript","status":state,"chromium":reference,"zig":actual})
    except FAILURES as exc:
        js_out=not_run(jkeys,"javascript",f"Browser workload could not run: {exc}")
    try:
        refs=browser_reference(css,exe)
        css_out=[]
        for case in css:
            try:
                actual=native_visible(zig_css,case)
                state="pass" if actual==refs[case.id] else "fail"
                details={"zig":actual}
            except FAILURES as exc:
                state="not_run" if isinstance(exc,OSError) else "fail"
                details={"reason":str(exc)[:400]}
            css_out.append({"id":case.id,"feature":case.feature,"lane":"css","status":state,"chromium":refs[case.id],**details})
    except FAILURES as exc:
        css_out=not_run(ckeys,"css",f"Browser workload could not run: {exc}")
    try:
        if not zig_html.is_file():
            raise FileNotFoundError("Native Zig HTML tree executable is unavailable.")
        html_out=html_chromium.compare(exe,zig_html)
        if [row.get("id") for row in html_out] != [key for key,_ in hkeys]:
            raise ValueError("Invalid or incomplete HTML paired results")
    except FAILURES as exc:
        html_out=not_run(hkeys,"html",f"Browser workload could not run: {exc}")
    return identity,js_out+css_out+html_out

def summarize(identity,rows):
    expected={key:"javascript" for key,_,_ in cases()}
    expected.update({c.id:"css" for c in fixtures()})
    expected.update({key:"html" for key,_,_ in html_chromium.cases()})
    if len(rows)!=len(expected) or {r["id"] for r in rows}!=set(expected):
        raise ValueError("Incomplete or duplicate target cases")
    for row in rows:
        if row.get("lane")!=expected[row["id"]] or row.get("status") not in ("pass","fail","not_run"):
            raise ValueError("Unexpected lane or status")
        if row["status"]=="pass" and (identity is None or "chromium" not in row or "zig" not in row):
            raise ValueError("Passed parity requires paired Chromium and Zig observations")
    counts=Counter(r["status"] for r in rows)
    lanes={}
    for lane in ("html","css","javascript"):
        tally=Counter(r["status"] for r in rows if r["lane"]==lane)
        lanes[lane]={k:tally[k] for k in ("pass","fail","not_run")}
    result="blocked" if counts["not_run"] else "mismatch" if counts["fail"] else "fixture_parity"
    if result=="fixture_parity" and (not identity or counts["pass"]!=len(expected)):
        raise ValueError("Chromium fixture parity requires actual complete paired observations")
    return {"target":"Chromium","browser":identity,
            "scope":"Selected HTML DOM trees, 100 JS primitive/scoping cases, and 100 CSS computed-display cases. Not all standards, browser APIs, layout, or paint parity.",
            "status":result,"counts":{k:counts[k] for k in ("pass","fail","not_run")},"lanes":lanes,"cases":rows}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path)
    p.add_argument("--expected-version")
    for kind in ("js","css"):
        d,n=BINARIES[kind]
        p.add_argument("--zig-"+kind,type=Path,default=ROOT/d/"zig-out"/"bin"/n)
    p.add_argument("--zig-html",type=Path,default=ROOT/"zig-browser-html-oracle-v6/zig-out/bin/zig-html-tree")
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    found=a.chromium or next((x for name in ("chromium","google-chrome","chromium-browser","chrome") if (x:=shutil.which(name))),None)
    report=summarize(*run(found,a.expected_version,a.zig_js.resolve(),a.zig_css.resolve(),a.zig_html.resolve()))
    a.output.write_text(json.dumps(report,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print(report["status"],report["counts"])
    return {"fixture_parity":0,"mismatch":1,"blocked":2}[report["status"]]

if __name__=="__main__":
    sys.exit(main())
