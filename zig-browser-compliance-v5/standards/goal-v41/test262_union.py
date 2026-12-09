"""Compute source-verified Test262 percentages without double counting lanes."""
from argparse import ArgumentParser
from collections import Counter,defaultdict
from hashlib import sha256
import json
from pathlib import Path
import subprocess

PIN="169bb1606b2fa39589677883e833eb5ebf210cd9"
CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
TOTAL=53832
TARGET=(TOTAL+9)//10

def read(path):
    raw=path.read_bytes()
    return json.loads(raw),sha256(raw).hexdigest()

def main():
    p=ArgumentParser(description=__doc__)
    for name in ("repo","baseline","functions","migration","exceptions","string-units","closed","output"):
        p.add_argument("--"+name,type=Path,required=True)
    a=p.parse_args()
    def git(*args):
        return subprocess.check_output(["git","-C",str(a.repo),*args])
    tree={}
    for record in git("ls-tree","-r","-z",PIN,"test/").split(b"\0"):
        if not record:continue
        info,name=record.split(b"\t",1); path=name.decode()
        if path.endswith(".js") and not path.endswith("_FIXTURE.js"):
            tree[path]=info.split()[-1].decode()
    assert len(tree)==TOTAL,(len(tree),TOTAL)
    blob_cache={}
    seen=set(); rows=[]; segments={}
    def add(name,path,result):
        checked={}
        for case,blob,h in result:
            assert case not in checked and case in tree and (blob is None or tree[case]==blob),case
            # Compare original Git bytes, never rewritten strict-mode prefixes.
            b=tree[case]
            if b not in blob_cache:blob_cache[b]=sha256(git("cat-file","blob",b)).hexdigest()
            assert h==blob_cache[b],case
            checked[case]=h
        ids=set(checked)
        rows.append(dict(lane=name, lane_verified=len(ids), additional_unique=len(ids-seen),
                         overlap=len(ids&seen),report_sha256=sha256(path.read_bytes()).hexdigest()))
        segments[name]=sorted(ids)
        seen.update(ids)
    b,_=read(a.baseline)
    assert b["revision"]==PIN and b["paired_matches"]==399 and b["browser"]["sha256"]==CHROME
    add("frozen",a.baseline,((x["path"],x["blob"],x["sha256"]) for x in b["eligible_cases"] if x["zig"]==x["chromium"]=="match"))
    for name,path in (("functions",a.functions),("exceptions",a.exceptions)):
        d,_=read(path)
        assert d["test262_revision"]==PIN and d["chromium_sha256"]==CHROME
        if name=="exceptions":
            assert all(x["modes"] and all(m["status"]=="pass" for m in x["modes"]) for x in d["cases"] if x["status"]=="pass")
        add(name,path,((x["case"],x.get("git_blob"),x["source_sha256"]) for x in d["cases"] if x["status"]=="pass"))
    m,_=read(a.migration)
    assert m["test262_revision"]==PIN and m["full_standalone_inventory"]==TOTAL
    for x in m["files"]:
        if x["verified"]:
            assert x["modes"] and all(r["zig"]==r["chromium"]=="match" and
              r["path"]==x["path"] and r["sha256"]==x["modes"][0]["sha256"] for r in x["modes"])
    add("exact pin migration",a.migration,((x["path"],x["modes"][0]["blob"],x["modes"][0]["sha256"]) for x in m["files"] if x["verified"]))
    s,_=read(a.string_units)
    assert s["test262_revision"]==PIN and s["chromium_sha256"]==CHROME
    add("UTF-16 string units",a.string_units,((x["path"],x["git_blob"],x["sha256"]) for x in s["files"]
        if x["pass"] and x["modes"] and all(v["pass"] for v in x["modes"].values())))
    d,_=read(a.closed)
    assert d["revision"]==PIN and d["browser"]["sha256"]==CHROME
    all_modes=defaultdict(list)
    for r in d["results"]:all_modes[r["path"]].append(r)
    details=d["admitted_details"]
    good={id for id,rows_ in all_modes.items()
        if sorted(m["mode"] for m in rows_)==sorted(details[id]["modes"]) and all(m["zig"]==m["chromium"]=="match" for m in rows_)}
    assert good==set(d["verified_ids"]) and len(good)==d["verified_all_required_modes"]
    add("expanded closed runner",a.closed,((i,details[i]["blob"],details[i]["sha256"]) for i in sorted(good)))
    for i,r in enumerate(rows):
        assert r["lane_verified"]==len(segments[r["lane"]])
    out=dict(pin=PIN,chromium_sha256=CHROME,total_standalone_files=TOTAL,target_10_percent=TARGET,
      verified_unique=len(seen),verified_pct=100*len(seen)/TOTAL,remaining_to_target=max(TARGET-len(seen),0),
      verified_prior_checkpoint=433,net_additions=len(seen)-433,lanes=rows,segments=segments,
      verified_groups=Counter("/".join(x.split("/")[1:4]) for x in seen))
    a.output.write_text(json.dumps(out,indent=2,sort_keys=True)+"\n")
    print(f"{len(seen)}/{TOTAL} ({100*len(seen)/TOTAL:.3f}%), +{len(seen)-433}; needs {max(TARGET-len(seen),0)} more for 10%.")

if __name__=="__main__":
    main()
