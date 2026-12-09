"""Replay native CSS variable pairs against frozen v14 Chromium evidence."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

from wide_css_native_retest_v13 import run
from wide_css import git_blobs,run_pair,serve,zig_pixels
from css_variable_comparison_v14 import compare

sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
from chromium_gate import chromium_identity


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for opt in ("baseline","git-tree","source","zig","chromium","svg-rasterizer","output"):
        p.add_argument("--"+opt,type=Path,required=True)
    a=p.parse_args()
    before_bytes=a.baseline.read_bytes()
    digest=hashlib.sha256(before_bytes).hexdigest()
    if digest!="24f801e4b29d23c20a14b597f568a6e88f5778a0f10cffdd0aa1e508acab8b0b":
        raise ValueError("Wrong immutable checkpoint-14 CSS category evidence")
    old=json.loads(before_bytes)
    if len(old["pairs"])!=128:
        raise ValueError("Expected complete frozen 128-pair category")
    exe,version,sha=chromium_identity(a.chromium,"158.0.8127.107")
    if (version,sha)!=(old["browser"]["version"],old["browser"]["sha256"]):
        raise ValueError("Wrong Chromium pin")
    native=a.zig.resolve(strict=True)
    source=a.source.resolve(strict=True)
    raster=a.svg_rasterizer.resolve(strict=True)
    with TemporaryDirectory(prefix="wide-css-smoke-") as temp:
        smoke=zig_pixels(native,raster,b"<!doctype html><p>Ink</p>",Path(temp),"smoke")
        if isinstance(smoke,dict):
            raise ValueError(f"Expected a working zig-styled-browser snapshot CLI: {smoke}")
    blobs=git_blobs(a.git_tree.resolve(strict=True))
    with ThreadPoolExecutor(max_workers=4) as pool:
        rows=list(pool.map(lambda row:run(row,source,blobs,native,raster),old["pairs"]))
    result={"scope":"Unchanged CSS variable WPT category with fresh Zig and frozen Chromium baseline. Fresh two-engine validation for each recovered case.",
            "inventory_sha256":old["inventory_sha256"],"browser":old["browser"],
            "baseline_sha256":digest,"pairs":rows}
    delta=compare(old,result)
    by_url={row["url"]: row for row in rows}
    server,worker,pages=serve()
    try:
        fresh=[]
        for url in delta["recovered"]:
            prior=by_url[url]
            case={k:prior[k] for k in ("test","reference","test_blob","reference_blob","operator","url")}
            replay=run_pair(case,source,blobs,exe,native,raster,server,pages)
            if not replay["chromium"]==prior["chromium"] or replay["paired"]!="both_match_upstream_relationship":
                raise ValueError(f"Recovered reftest didn't replay faithfully: {url}")
            fresh.append(replay)
    finally:
        server.shutdown()
        server.server_close()
        worker.join()
    result["fresh_recovered_pairs"]=fresh
    result["counts"]={"zig":dict(Counter(r["zig"]["status"] for r in rows)),"paired":dict(Counter(r["paired"] for r in rows))}
    result["comparison"]=delta
    a.output.write_text(json.dumps(result,indent=2)+"\n")
    print(result["counts"],delta)
    return int(bool(delta["regressed"]))

if __name__=="__main__":
    raise SystemExit(main())
