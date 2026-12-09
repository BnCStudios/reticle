"""Reconstruct every previously verified path from the final checkpoint reruns."""
import argparse
import json
from pathlib import Path

from verify_progress import CHROMIUM, PIN, collect, digest, load

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("prior-union","prior-delta","runs","harness","output"):
        p.add_argument("--"+name,type=Path,required=True)
    a=p.parse_args()
    b,v=load(a.prior_union),load(a.prior_delta)
    base={i for r in b["segments"].values() for i in r}|{i for r in v["lanes"] for i in r["files"]}
    assert len(base)==868
    h=digest(a.harness)
    all_good=set()
    replay={}
    def add(name,ids):
        all_good.update(ids)
        replay[name]=dict(verified=len(ids),sha256=digest(a.runs/name))
    for n in ("closed-regression.json","frozen-modes-final.json","function-modes-final.json",
              "aggregates-regression.json","deletes-regression.json"):
        d=load(a.runs/n)
        if not (d.get("pin",d.get("revision"))==PIN and d["browser"]["sha256"]==CHROMIUM and d["native_sha256"]==h):
            raise ValueError(f"Unexpected final execution identity for {n}")
        add(n,set(collect(d)))
    n="strings-regression.json"
    d=load(a.runs/n)
    assert d["native_harness_sha256"]==h and d["chromium_sha256"]==CHROMIUM and d["test262_revision"]==PIN
    add(n,{x["path"] for x in d["files"] if x["pass"] and x["modes"] and all(m["pass"] for m in x["modes"].values())})
    n="pin-migration-regression.json"
    d=load(a.runs/n)
    assert d["native_sha256"]==h and d["chromium"]["sha256"]==CHROMIUM and d["test262_revision"]==PIN
    add(n,{x["path"] for x in d["files"] if x["verified"] and x["modes"]
           and all(m["zig"]==m["chromium"]=="match" for m in x["modes"])})
    n="exceptions-regression.json"
    d=load(a.runs/n)
    assert d["chromium_sha256"]==CHROMIUM and d["test262_revision"]==PIN
    add(n,{x["case"] for x in d["cases"] if x["status"]=="pass" and x["modes"]
           and all(m["status"]=="pass" for m in x["modes"])})
    lost=sorted(base-all_good)
    if lost:
        raise ValueError("Regressed prior verified paths: "+repr(lost))
    result=dict(prior_files=len(base),prior_reconfirmed=len(base&all_good),lost=lost,
                pinned_test262=PIN,chromium_sha256=CHROMIUM,native_sha256=h,replays=replay)
    a.output.write_text(json.dumps(result,indent=2)+"\n")
    print("All 868 prior paths retained on the final build.")

if __name__=="__main__":
    main()
