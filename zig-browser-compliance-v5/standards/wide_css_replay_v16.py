"""Compare candidate native CSS raster results against sealed same-case Chromium proof."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

from wide_css import CHROMIUM, REVISION, git_blobs, run_pair, serve, write_json, zig_pixels
from wide_css_batch_v16 import CASE_KEYS, INVENTORY_SHA, N_SHARDS, seal, shard
from wide_css_native_retest_v13 import run

sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
from chromium_gate import chromium_identity

PASS="both_match_upstream_relationship"


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("git-tree","source","inventory","chromium","zig","svg-rasterizer","baseline-directory","output-directory"):
        p.add_argument("--"+name,type=Path,required=True)
    p.add_argument("--shards",nargs="+",type=int,required=True)
    p.add_argument("--jobs",default=4,type=int)
    a=p.parse_args()
    if (not 1 <= a.jobs <= 8 or len(set(a.shards))!=len(a.shards)
            or not all(0 <= i < N_SHARDS for i in a.shards)):
        p.error("Expected distinct shard indices from 0 to 31 and 1–8 workers.")
    blobs=git_blobs(a.git_tree.resolve(strict=True))
    all_cases=seal(a.inventory,blobs)
    chrome,version,sha=chromium_identity(a.chromium,CHROMIUM)
    zig=a.zig.resolve(strict=True)
    raster=a.svg_rasterizer.resolve(strict=True)
    source=a.source.resolve(strict=True)
    with TemporaryDirectory(prefix="wide-css-replay-smoke-") as temp:
        if isinstance(zig_pixels(zig,raster,b"<!doctype html><p>Ink</p>",Path(temp),"smoke"),dict):
            raise ValueError("Expected a working styled Zig snapshot CLI.")
    result=0
    for i in a.shards:
        filename=f"css-{i:02d}-of-{N_SHARDS}.json"
        target=a.output_directory/filename
        if target.exists():
            raise ValueError(f"Refusing to overwrite output shard {i}.")
        raw=(a.baseline_directory/filename).read_bytes()
        before=json.loads(raw)
        enrolled=[r for r in all_cases if shard(r["url"])==i]
        if (before["revision"]!=REVISION or before["inventory_sha256"]!=INVENTORY_SHA
                or before["chromium"]!={"version":version,"sha256":sha}
                or before["shard"]["index"]!=i
                or [{k:r[k] for k in CASE_KEYS} for r in before["results"]]!=enrolled):
            raise ValueError(f"Exact baseline inputs disagree for shard {i}.")
        with ThreadPoolExecutor(max_workers=a.jobs) as pool:
            rows=list(pool.map(lambda r:run(r,source,blobs,zig,raster),before["results"]))
        passed_before={r["url"] for r in before["results"] if r["paired"]==PASS}
        passed_after={r["url"] for r in rows if r["paired"]==PASS}
        recovered=sorted(passed_after-passed_before)
        regressed=sorted(passed_before-passed_after)
        fresh=[]
        if recovered:
            wanted=set(recovered)
            candidates=[{k:r[k] for k in CASE_KEYS} for r in rows if r["url"] in wanted]
            prior={r["url"]:r["chromium"] for r in rows if r["url"] in wanted}
            server,worker,pages=serve()
            try:
                with ThreadPoolExecutor(max_workers=a.jobs) as pool:
                    fresh=list(pool.map(lambda r:run_pair(r,source,blobs,chrome,zig,raster,server,pages),candidates))
            finally:
                server.shutdown()
                server.server_close()
                worker.join()
            if any(r["chromium"]!=prior[r["url"]] or r["paired"]!=PASS for r in fresh):
                raise ValueError(f"A recovered case failed to reproduce its Chromium proof on shard {i}.")
        delta={"before":len(passed_before),"after":len(passed_after),"recovered":recovered,"regressed":regressed}
        result|=bool(regressed)
        write_json(target,{
            **before,"scope":"Same-case native replay; frozen Chromium evidence; all gains rechecked in both.",
            "baseline_sha256":hashlib.sha256(raw).hexdigest(),
            "native_sha256":hashlib.sha256(zig.read_bytes()).hexdigest(),"baseline_native_sha256":before["native_sha256"],
            "counts":{"selected":len(rows),"eligible":len(all_cases),
                      "chromium":dict(Counter(r["chromium"]["status"] for r in rows)),
                      "zig":dict(Counter(r["zig"]["status"] for r in rows)),
                      "paired":dict(Counter(r["paired"] for r in rows))},
            "results":rows,"delta":delta,"fresh_recovered_pairs":fresh,
        })
        print(json.dumps({"shard":i,"selected":len(rows),**delta}),flush=True)
    return int(result)


if __name__=="__main__":
    raise SystemExit(main())
