"""Run all sealed Appendix A reftests with the native and Chromium raster adapters."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
STANDARDS = HERE.parent if (HERE.parent / "wide_css.py").is_file() else HERE.parent / "zig-browser-compliance-v5" / "standards"
sys.path.insert(0, str(STANDARDS))
from wide_css import CHROMIUM, git_blobs, run_pair, serve, write_json
from wide_css_batch_v16 import chromium_identity, seal

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("git-tree","source","inventory","chromium","native","svg-rasterizer","output"):
        p.add_argument("--"+name,type=lambda v:Path(v).resolve(),required=True)
    p.add_argument("--fixture-block-flow",action="store_true",help="Separate opt-in native geometry profile; never mark as a default snapshot pass.")
    a=p.parse_args()
    ch,version,hash_=chromium_identity(a.chromium,CHROMIUM)
    blobs=git_blobs(a.git_tree)
    roster=[c for c in seal(a.inventory,blobs) if "/css/css-color/deprecated-sameas-" in c["url"]]
    assert len(roster)==23 and all(c["operator"]=="==" for c in roster)
    server,worker,pages=serve()
    profile={"native_args": ("--fixture-block-flow",)} if a.fixture_block_flow else {}
    try:
        with ThreadPoolExecutor(max_workers=4) as workers:
            results=list(workers.map(lambda case:run_pair(case,a.source,blobs,ch,a.native,a.svg_rasterizer,server,pages,**profile),roster))
    finally:
        server.shutdown()
        server.server_close()
        worker.join()
    out={"scope":"23 exact WPT CSS Color 4 deprecated aliases; static unmodified test/reference bytes and intra-browser raster equivalence.",
         "native_profile":"fixture-block-flow" if a.fixture_block_flow else "default",
         "native_sha256":sha256(a.native.read_bytes()).hexdigest(),"chromium_version":version,"chromium_sha256":hash_,
         "dispositions":dict(Counter(row["paired"] for row in results)),"results":results}
    a.output.parent.mkdir(parents=True,exist_ok=True)
    write_json(a.output,out)
    print(json.dumps(out["dispositions"]))
    return int(any(r["zig"]["status"]!="pass" or r["chromium"]["status"]!="pass" for r in results))

if __name__=="__main__":raise SystemExit(main())
