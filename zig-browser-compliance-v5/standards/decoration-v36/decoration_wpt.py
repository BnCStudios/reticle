"""Run every matching named decoration case in the existing pinned sealed WPT roster."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import re
import sys
from tempfile import TemporaryDirectory
from functools import partial

location=Path(__file__).resolve().parent
directory=location.parent
if not (directory/"wide_css.py").is_file():
    directory=directory/"zig-browser-compliance-v5"/"standards"
sys.path.insert(0,str(directory))
from wide_css import REVISION, git_blobs, pair_status, safety, verified_bytes, zig_pixels

PATTERNS={
    "margin-collapse": re.compile(r"margin(?:[-_].*)?collap|collaps(?:ing|e)[-_]?margin",re.I),
    "opacity": re.compile("opacit",re.I),
    "border": re.compile(r"border-(top|right|bottom|left|width|color|style|shorthand)",re.I),
}
PROFILE=("--certify-static","--standards-body-flow")
SIDES=("test","reference")
def digest(raw): return sha256(raw).hexdigest()

def execute(row,a,blobs):
    with TemporaryDirectory(prefix="zig-decoration-wpt-") as temp:
        bodies=[verified_bytes(a.source/row[k],blobs[row[k]]) for k in SIDES]
        if any(safety(b) for b in bodies):
            raise ValueError("Not a sealed script-free input")
        attempts=[zig_pixels(a.native,a.rasterizer,b,Path(temp),k,native_args=PROFILE)
                  for b,k in zip(bodies,SIDES,strict=True)]
    excluded={k:v for k,v in zip(SIDES,attempts,strict=True) if isinstance(v,dict)}
    if excluded:
        outcome={"status":"error" if any(v["status"]=="error" for v in excluded.values()) else "unsupported",
                 "details":excluded}
    else:
        outcome=pair_status(*attempts,row["operator"])
    return {**row,"standards_body":outcome}
def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("baseline","native","source","git-tree","rasterizer","output"):
        p.add_argument("--"+k,type=Path,required=True)
    a=p.parse_args()
    baseline=a.baseline.read_bytes()
    m=json.loads(baseline)
    assert m["wpt_revision"]==REVISION and m["summary"]["eligible"]==4716 and len(m["results"])==4716
    assert len({r["url"] for r in m["results"]})==len(m["results"])
    selected=[]
    for r in m["results"]:
        basename=Path(r["test"]).name
        tags=[k for k,pattern in PATTERNS.items() if pattern.search(basename)]
        if tags:selected.append({**r,"name_lanes":tags})
    with ThreadPoolExecutor(max_workers=4) as workers:
        results=list(workers.map(partial(execute,a=a,blobs=git_blobs(a.git_tree)),selected))
    report={
        "scope":"All named margin-collapse, opacity, and border-side cases in the sealed script-free catalog, exact inputs. Native standards-body profile; reference from same pinned baseline, no new Chromium run. Not the entire CSS suite.",
        "wpt_revision":REVISION,"baseline_sha256":digest(baseline),"native_sha256":digest(a.native.read_bytes()),
        "manifest_sealed_cases":len(m["results"]),
        "selected_cases":len(results),
        "lane_memberships":dict(Counter(t for r in results for t in r["name_lanes"])),
        "native":dict(Counter(r["standards_body"]["status"] for r in results)),
        "chromium":dict(Counter(r["chromium"]["status"] for r in results)),
        "paired":sum(r["standards_body"]["status"]==r["chromium"]["status"]=="pass" for r in results),
        "results":results,
    }
    a.output.write_text(json.dumps(report,indent=2)+"\n")
    print(json.dumps({k:v for k,v in report.items() if k!="results"}))
if __name__=="__main__":main()
