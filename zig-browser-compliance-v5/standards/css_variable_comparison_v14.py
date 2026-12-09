"""Ahead of the variable work, replay exact WPT pairs plus authored semantics controls."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

HERE=Path(__file__).resolve().parent
sys.path.insert(0,str(HERE.parent))
from wide_css import git_blobs, pair_status, run_pair, serve, zig_pixels
from chromium_gate import chromium_identity
from chrome_output import parse_pre

PAIRS={"variable-supports-09.html","variable-supports-60.html"}
CONTROLS={
 "unused_fallback_cycle":
    "p{--safe:green;--a:var(--safe,var(--b));--b:var(--safe,var(--a));color:var(--a,red)}",
 "active_self_cycle":
    "p{--a:var(--a,red);color:var(--a,green)}",
 "computed_value_before_inheritance":
    "body{--seed:green;--shared:var(--seed)}p{--seed:red;color:var(--shared,red)}",
 "invalid_at_computed_value_no_earlier_revival":
    "body{color:green}p{color:red;color:var(--missing)}",
 "case_sensitive_custom_properties":
    "p{--Key:green;--key:red;color:var(--Key)}",
 "important_cascades_before_substitution":
    "p{--key:green!important;--key:red;color:var(--key)}",
}
MARKUP="<p id='probe'>Ink</p>"


def control(chrome,zig,raster,css,expected="green"):
    expected_rgb={"green":"rgb(0, 128, 0)", "red":"rgb(255, 0, 0)"}[expected]
    fixture=f"<!doctype html><style>{css}</style>{MARKUP}"
    script="""<pre id="result"></pre><script>
document.getElementById("result").textContent=JSON.stringify(getComputedStyle(document.getElementById("probe")).color)
</script>"""
    with TemporaryDirectory(prefix="css-var-preflight-") as temp:
        root=Path(temp)
        source=root/"trusted.html"
        source.write_text(fixture+script,encoding="utf-8")
        browser=subprocess.run([str(chrome),"--headless","--dump-dom","--disable-background-networking","--no-first-run",
            f"--user-data-dir={root/'profile'}",source.as_uri()],capture_output=True,check=True,text=True,timeout=20)
        actual=json.loads(parse_pre(browser.stdout,"result"))
        observation=zig_pixels(zig,raster,fixture.encode(),root,"control")
        if not isinstance(observation,dict):
            ref=zig_pixels(zig,raster,(f"<!doctype html><style>p{{color:{expected}}}</style>"+MARKUP).encode(),root,"reference")
            if isinstance(ref,dict):
                raise ValueError("Native simple color control cannot render")
            observation=pair_status(observation,ref,"==")
    return {"expected_css_color":expected_rgb,"chromium_css_color":actual,"zig":observation,"source":fixture}


def compare(before,current):
    if (before["inventory_sha256"],before["browser"]) != (current["inventory_sha256"],current["browser"]):
        raise ValueError("Category inventory or browser identity changed")
    old={r["url"]:r for r in before["pairs"]}
    new={r["url"]:r for r in current["pairs"]}
    if not old or set(old)!=set(new) or len(old)!=len(before["pairs"]) or len(new)!=len(current["pairs"]):
        raise ValueError("Missing, changed or duplicate category IDs")
    became_pass=[]
    stopped_passing=[]
    for url, row in new.items():
        prior=old[url]
        for key in ("test_blob","reference_blob","operator","chromium"):
            if row[key]!=prior[key]:
                raise ValueError(f"Source or reference evidence changed for {url}")
        label="both_match_upstream_relationship"
        if row["paired"]==label and prior["paired"]!=label:
            became_pass.append(url)
        if prior["paired"]==label and row["paired"]!=label:
            stopped_passing.append(url)
    return {"recovered":sorted(became_pass),"regressed":sorted(stopped_passing)}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ("git-tree","source","report","chromium","zig","svg-rasterizer","output"):
        p.add_argument("--"+arg,type=Path,required=True)
    p.add_argument("--category-inventory", type=Path,
                   help="Run every eligible css/css-variables entry from the existing broad inventory")
    p.add_argument("--jobs",type=int,default=4)
    p.add_argument("--before", type=Path, help="Compare to an immutable baseline from the same category")
    a=p.parse_args()
    if not 1 <= a.jobs <= 8:
        p.error("Jobs must be 1–8")
    report_meta=a.report.read_bytes()
    chrome,version,digest=chromium_identity(a.chromium,"158.0.8127.107")
    report=json.loads(report_meta)
    cases=[{k:r[k] for k in ("test","reference","test_blob","reference_blob","operator","url")} for r in report["results"]
           if Path(r["url"]).name in PAIRS]
    if {Path(r["url"]).name for r in cases}!=PAIRS or len(cases)!=2:
        raise ValueError("Missing expected upstream pair")
    inventory_sha = None
    if a.category_inventory:
        inventory_bytes=a.category_inventory.read_bytes()
        inventory_sha=hashlib.sha256(inventory_bytes).hexdigest()
        inventory=json.loads(inventory_bytes)
        if inventory["revision"]!=report["revision"]:
            raise ValueError("Wrong inventory pin")
        cases=[r for r in inventory["eligible"] if r["test"].startswith("css/css-variables/")]
        if not {Path(r["url"]).name for r in cases} >= PAIRS or len({r["url"] for r in cases})!=len(cases):
            raise ValueError("Missing or duplicated category fixture")
    blobs=git_blobs(a.git_tree.resolve())
    source=a.source.resolve()
    native=a.zig.resolve()
    raster=a.svg_rasterizer.resolve()
    server,thread,pages=serve()
    try:
        with ThreadPoolExecutor(max_workers=a.jobs) as pool:
            results=list(pool.map(lambda case:run_pair(case,source,blobs,chrome,native,raster,server,pages),cases))
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
    controls={name:control(chrome,a.zig.resolve(),a.svg_rasterizer.resolve(),css) for name,css in CONTROLS.items()}
    counts={"paired":dict(Counter(r["paired"] for r in results)),
            "chromium":dict(Counter(r["chromium"]["status"] for r in results)),
            "zig":dict(Counter(r["zig"]["status"] for r in results))}
    output={"scope":"Exact pinned WPT static category pairs plus six separately authored controls (not WPT).",
            "inventory_sha256":inventory_sha,"browser":{"version":version,"sha256":digest},
            "native_executable_sha256":hashlib.sha256(native.read_bytes()).hexdigest(),
            "counts":counts,"pairs":results,"controls":controls}
    if a.before:
        output["comparison"]=compare(json.loads(a.before.read_bytes()),output)
    a.output.write_text(json.dumps(output,indent=2)+"\n")
    for r in results:
        if Path(r["url"]).name in PAIRS:
            print(r["url"], r["chromium"]["status"], r["zig"]["status"], r["zig"].get("different_pixels"))
    print(counts)
    for name,c in controls.items():
        print(name,c["chromium_css_color"],c["zig"]["status"],c["zig"].get("error"))
    if not all(c["chromium_css_color"]==c["expected_css_color"] for c in controls.values()):
        raise ValueError("A proposed browser expectation was wrong. Review the evidence.")
    return int(bool(output.get("comparison",{}).get("regressed")))

if __name__=="__main__":
    raise SystemExit(main())
