"""Verify actual pinned fixture identities, canonical harness, and final union."""
import argparse
from collections import defaultdict
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import re
import yaml

PIN="169bb1606b2fa39589677883e833eb5ebf210cd9"
CHROMIUM="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
TOTAL=53832
TARGET=1346

def digest(file):
    return sha256(file.read_bytes()).hexdigest()

def load(path):
    return json.loads(path.read_bytes())

def expected_modes(raw):
    m=re.search(rb"/\*---([\s\S]+?)---\*/",raw)
    if m is None:
        raise ValueError("No Test262 metadata")
    meta=yaml.safe_load(m[1])
    flags=set(meta.get("flags") or ())
    if "raw" in flags or "module" in flags or "async" in flags:
        raise ValueError(f"Unsupported profile flags: {flags}")
    if "onlyStrict" in flags:
        return ["strict"]
    return ["non_strict"] if "noStrict" in flags else ["non_strict","strict"]

def collect(lane):
    details=lane["admitted_details"]
    rows=defaultdict(list)
    for row in lane["results"]:
        rows[row["path"]].append(row)
    if set(rows)!=set(details):
        raise ValueError("Roster not completely run")
    good={}
    for path,rs in rows.items():
        before=sorted(details[path]["modes"])
        after=sorted(r["mode"] for r in rs)
        if before!=after or len(set(after))!=len(rs):
            raise ValueError(f"Incomplete or duplicate modes in {path}")
        if all(r["zig"]==r["chromium"]=="match" for r in rs):
            good[path]=details[path]
    if set(lane["verified_ids"])!=set(good) or len(good)!=lane["verified_all_required_modes"]:
        raise ValueError("Claimed result does not match execution outcomes")
    return good

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("repo","prior-union","prior-delta","harness","output"):
        p.add_argument("--"+key,type=Path,required=True)
    p.add_argument("--lane",action="append",type=Path,required=True)
    p.add_argument("--gate",action="store_true")
    a=p.parse_args()
    def git(*args):
        return subprocess.check_output(["git","-C",str(a.repo),*args])
    b,v=load(a.prior_union),load(a.prior_delta)
    assert b["pin"]==v["pin"]==PIN and b["chromium_sha256"]==v["chromium_sha256"]==CHROMIUM
    prior={x for s in b["segments"].values() for x in s}|{x for s in v["lanes"] for x in s["files"]}
    assert len(prior)==v["verified"]==868
    tree={}
    for row in git("ls-tree","-r","-z",PIN,"test/").split(b"\0"):
        if row:
            t,n=row.split(b"\t",1)
            k=n.decode()
            if k.endswith(".js") and not k.endswith("_FIXTURE.js"):
                tree[k]=t.split()[-1].decode()
    assert len(tree)==TOTAL and prior<=set(tree)
    latest=set()
    canonical=digest(a.harness)
    lanes=[]
    for path in a.lane:
        d=load(path)
        assert d.get("pin",d.get("revision"))==PIN and d["browser"]["sha256"]==CHROMIUM
        assert d.get("standalone",TOTAL)==TOTAL
        assert d["native_sha256"]==canonical,path
        good=collect(d)
        for k,meta in good.items():
            blob=tree[k]
            raw=git("cat-file","blob",blob)
            assert blob==meta["blob"] and sha256(raw).hexdigest()==meta["sha256"],k
            assert sorted(expected_modes(raw))==sorted(meta["modes"]),k
        ids=set(good)
        new=ids-prior-latest
        latest.update(ids)
        lanes.append(dict(evidence=path.name,sha256=digest(path),admitted=len(d["admitted_details"]),
                          attempted_modes=len(d["results"]),verified_all_modes=len(ids),
                          already_verified=len(ids)-len(new),new_verified=len(new),files=sorted(new)))
    n=len(prior|latest)
    result=dict(pin=PIN,chromium_sha256=CHROMIUM,native_sha256=canonical,total=TOTAL,previous=len(prior),
                verified=n,percent=100*n/TOTAL,added=n-len(prior),target_2_5=TARGET,
                reached_2_5=n>=TARGET,target_10=(TOTAL+9)//10,remaining_10=(TOTAL+9)//10-n,
                target_50=TOTAL//2,remaining_50=TOTAL//2-n,lanes=lanes,
                prior_reconfirmed_all_modes=len(prior&latest),prior_carried_from_v42=len(prior-latest),
                frozen_prior_sha256=digest(a.prior_union),v42_delta_sha256=digest(a.prior_delta))
    a.output.write_text(json.dumps(result,indent=2)+"\n")
    print(f"{n:,}/{TOTAL:,} ({result['percent']:.4f}%), +{n-len(prior)}; need {max(0,TARGET-n)} to 2.5%.")
    return int(a.gate and n<TARGET)

if __name__=="__main__":
    raise SystemExit(main())
