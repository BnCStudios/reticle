"""Verify immutable prior union and newly compared same-pin object file modes."""
import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import subprocess

PIN="169bb1606b2fa39589677883e833eb5ebf210cd9"
CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
TOTAL=53832

def read(path):
    raw=path.read_bytes()
    return json.loads(raw),hashlib.sha256(raw).hexdigest()

def all_modes(d):
    rows=defaultdict(list)
    for r in d["results"]:
        rows[r["path"]].append(r)
    return {k for k,items in rows.items() if sorted(r["mode"] for r in items)==sorted(d["admitted_details"][k]["modes"])
            and all(r["zig"]==r["chromium"]=="match" for r in items)}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("prior","aggregate","delete","frozen","prior-closed","regressed-closed","repo","output"):
        p.add_argument("--"+key,type=Path,required=True)
    a=p.parse_args()
    prior,ps=read(a.prior)
    assert prior["pin"]==PIN and prior["total_standalone_files"]==TOTAL
    old={x for group in prior["segments"].values() for x in group}
    assert len(old)==prior["verified_unique"]==838
    frozen,fr=read(a.frozen)
    assert frozen["revision"]==PIN and frozen["browser"]["sha256"]==CHROME and frozen["paired_matches"]==399
    assert {x["path"] for x in frozen["eligible_cases"] if x["zig"]==x["chromium"]=="match"}==set(prior["segments"]["frozen"])
    old_wide,oldw=read(a.prior_closed); new_wide,neww=read(a.regressed_closed)
    assert old_wide["revision"]==new_wide["revision"]==PIN and old_wide["admitted_details"]==new_wide["admitted_details"]
    before,after=all_modes(old_wide),all_modes(new_wide)
    assert before==set(old_wide["verified_ids"]) and after==set(new_wide["verified_ids"])
    lost=sorted(before-after)
    assert not lost,lost
    new=set()
    lanes=[]
    compared_binary=None
    for path,label in [(a.aggregate,"own data records and sparse arrays"),(a.delete,"explicit deletion")]:
        lane,lsha=read(path)
        assert lane["pin"]==PIN and lane["browser"]["sha256"]==CHROME and lane["standalone"]==TOTAL
        assert compared_binary in (None,lane["native_sha256"])
        compared_binary=lane["native_sha256"]
        good=all_modes(lane)
        assert good==set(lane["verified_ids"])
        assert len(good)==lane["verified_all_required_modes"] and not (good & (old|new))
        for k in good:
            meta=lane["admitted_details"][k]
            assert k.startswith("test/") and k.endswith(".js") and "_FIXTURE" not in k
            blob=subprocess.check_output(["git","-C",str(a.repo),"rev-parse",PIN+":"+k]).decode().strip()
            assert blob==meta["blob"],k
            original=subprocess.check_output(["git","-C",str(a.repo),"cat-file","blob",blob])
            assert hashlib.sha256(original).hexdigest()==meta["sha256"],k
        lanes.append(dict(name=label,files=sorted(good),attempted=lane["admitted_files"],modes=lane["attempted_modes"],
                          new_verified=len(good),evidence_sha256=lsha))
        new.update(good)
    assert compared_binary==new_wide["native_sha256"]
    result=dict(pin=PIN,chromium_sha256=CHROME,native_sha256=compared_binary,total=TOTAL,previous=len(old),
                verified=len(old|new),percent=100*len(old|new)/TOTAL,added=len(new),
                target_10=(TOTAL+9)//10,remaining_10=(TOTAL+9)//10-len(old|new),
                target_50=TOTAL//2,remaining_50=TOTAL//2-len(old|new),prior_sha256=ps,lanes=lanes,
                regression={"frozen_399_sha256":fr,"closed_previous_sha256":oldw,"closed_current_sha256":neww,
                            "prior_closed_verified":len(before),"current_closed_verified":len(after),"lost":lost})
    a.output.write_text(json.dumps(result,indent=2)+"\n")
    print(f'{result["verified"]}/{TOTAL} ({result["percent"]:.3f}%), +{result["added"]}; {result["remaining_10"]} to 10%.')
if __name__=="__main__":
    main()
