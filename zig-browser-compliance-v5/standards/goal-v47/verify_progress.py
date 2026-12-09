"""Count unique unchanged Test262 files; keep prior retention and target auditable."""
import argparse
from collections import Counter
import importlib.util
import json
from pathlib import Path
import subprocess

path=Path(__file__).resolve().parent.parent/"goal-v43/verify_progress.py"
spec=importlib.util.spec_from_file_location("verify_v43",path)
v43=importlib.util.module_from_spec(spec)
spec.loader.exec_module(v43)
TOTAL=v43.TOTAL
TARGET=(TOTAL+9)//10

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("repo","prior-union","prior-v42","prior-v43","prior-v44","prior-v45","harness","output"):
        p.add_argument("--"+key,type=Path,required=True)
    p.add_argument("--lane",type=Path,action="append",required=True)
    p.add_argument("--gate",action="store_true")
    a=p.parse_args()

    b,d,q,z,y=map(v43.load,(a.prior_union,a.prior_v42,a.prior_v43,a.prior_v44,a.prior_v45))
    assert b["pin"]==d["pin"]==q["pin"]==z["pin"]==y["pin"]==v43.PIN
    prior={i for lst in b["segments"].values() for i in lst}
    for report in d,q,z,y:
        prior.update(i for group in report["lanes"] for i in group["files"])
    assert len(prior)==y["verified"]==3621
    def git(*args):
        return subprocess.check_output(["git","-C",str(a.repo),*args])
    tree={}
    for line in git("ls-tree","-r","-z",v43.PIN,"test/").split(b"\0"):
        if line:
            meta,path=line.split(b"\t",1)
            name=path.decode()
            if name.endswith(".js") and not name.endswith("_FIXTURE.js"):
                tree[name]=meta.split()[-1].decode()
    assert len(tree)==TOTAL and prior<=tree.keys()

    sha=v43.digest(a.harness)
    seen=set(); lanes=[]; known={}
    for path in a.lane:
        d=v43.load(path)
        assert v43.PIN==d.get("pin",d.get("revision")) and d["browser"]["sha256"]==v43.CHROMIUM
        assert d["native_sha256"]==sha and d.get("standalone",TOTAL)==TOTAL,path
        passing=v43.collect(d)
        for k,m in passing.items():
            obj=tree[k]
            if obj not in known:
                raw=git("cat-file","blob",obj)
                import hashlib
                known[obj]=hashlib.sha256(raw).hexdigest(),sorted(v43.expected_modes(raw))
            digest,modes=known[obj]
            assert obj==m.get("blob",m.get("oid")) and digest==m["sha256"] and modes==sorted(m["modes"]),k
        ids=set(passing)
        added=ids-prior-seen
        seen.update(ids)
        lanes.append(dict(report=path.name,sha256=v43.digest(path),admitted=len(d["admitted_details"]),
                          attempted_modes=len(d["results"]),mode_outcomes=dict(Counter(
                              r["zig"]+"/"+r["chromium"] for r in d["results"])),
                          passed_all_modes=len(ids),added=len(added),files=sorted(added)))
    total=len(prior|seen)
    report=dict(pin=v43.PIN,native_sha256=sha,chromium_sha256=v43.CHROMIUM,previous=len(prior),
                total=TOTAL,verified=total,percent=100*total/TOTAL,added=total-len(prior),
                target=TARGET,met=total>=TARGET,remaining=max(0,TARGET-total),
                remaining_10=(TOTAL+9)//10-total,remaining_50=TOTAL//2-total,
                prior_replayed_in_listed_reports=len(prior&seen),prior_not_reconfirmed_in_listed_reports=len(prior-seen),
                prior_progress_sha256=v43.digest(a.prior_v45),lanes=lanes)
    a.output.write_text(json.dumps(report,indent=2)+"\n")
    print(f"{total:,}/{TOTAL:,} = {report['percent']:.4f}%, +{report['added']}, need {report['remaining']} more to 10%",flush=True)
    return int(a.gate and not report["met"])
if __name__=="__main__":
    raise SystemExit(main())
