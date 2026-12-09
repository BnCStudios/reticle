"""Replay every sealed reftest whose filename targets HSL or HWB."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
from pathlib import Path

from wide_css_batch_v16 import (
    CHROMIUM, REVISION, chromium_identity, git_blobs, run_pair, seal, serve, write_json,
)
from wide_css_native_retest_v13 import run


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("git-tree","source","inventory","chromium","old-zig","zig","svg-rasterizer","output"):
        p.add_argument("--"+name,type=Path,required=True)
    a = p.parse_args()
    blobs=git_blobs(a.git_tree)
    cases=[r for r in seal(a.inventory,blobs)
           if any(n in Path(r["test"]).name.lower() for n in ("hsl","hwb"))]
    if not cases:
        raise ValueError("The pinned enrollment unexpectedly changed")
    browser,version,sha=chromium_identity(a.chromium,CHROMIUM)
    server,worker,pages=serve()
    try:
        def check(case):
            current=run_pair(case,a.source,blobs,browser,a.zig.resolve(),
                             a.svg_rasterizer,server,pages)
            old=run(current,a.source,blobs,a.old_zig.resolve(),a.svg_rasterizer)
            return {**current,"old_zig":old["zig"],"old_paired":old["paired"]}
        with ThreadPoolExecutor(max_workers=5) as e:
            rows=list(e.map(check,cases))
    finally:
        server.shutdown()
        server.server_close()
        worker.join()
    counts={key:dict(Counter(row[key] for row in rows)) for key in ("old_paired","paired")}
    lost=[row["url"] for row in rows if row["old_paired"]=="both_match_upstream_relationship" and row["paired"]!=row["old_paired"]]
    report={"scope":"Complete pinned sealed static reftest category by HSL/HWB filename; some fixtures also need layout, alpha, or CSS math.",
            "revision":REVISION,"browser":{"version":version,"sha256":sha},"counts":counts,"lost":lost,
            "native_sha256":hashlib.sha256(a.zig.read_bytes()).hexdigest(),"cases":rows}
    write_json(a.output,report)
    print(counts,flush=True)
    return bool(lost)


if __name__=="__main__":
    raise SystemExit(main())
