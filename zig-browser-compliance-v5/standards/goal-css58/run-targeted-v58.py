#!/usr/bin/env python3
"""Run only named targeted cohorts against a supplied immutable candidate."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys

def pin(p):
    return sha256(p.read_bytes()).hexdigest()

def main():
    cli=argparse.ArgumentParser(description=__doc__)
    for flag in ("workspace","release","catalog","plan","v57-ledger","native","output-dir"):
        cli.add_argument("--"+flag,type=Path,required=True)
    cli.add_argument("--lane",action="append",required=True)
    cli.add_argument("--jobs",type=int,choices=(1,2,3),default=2)
    args=cli.parse_args()
    base=Path(__file__).resolve().parent
    plan=json.loads(args.plan.read_bytes())
    assert not plan["score"] and plan["denominator"]==40514
    assert pin(args.catalog)==plan["catalog_sha256"] and pin(args.v57_ledger)==plan["v57_ledger_sha256"]
    assert set(args.lane)<=set(plan["lanes"])
    out=args.output_dir.resolve()
    out.mkdir(parents=True,exist_ok=True)
    groups={}
    digest=pin(args.native)
    multi=set()
    for name,g in plan["profile_groups"].items():
        ids=[v for v in g["ids"] if set(args.lane)&set(plan["origins_by_id"][v])]
        if not ids:continue
        assert not multi.intersection(ids)
        multi.update(ids)
        file=out/f"{name}-ids.txt"
        file.write_text("\n".join(ids)+"\n")
        full=out/f"{name}-full.json.gz"
        small=out/f"{name}.json.gz"
        cmd=[sys.executable,str(base/"static-census.py"),"--workspace",str(args.workspace),"--release",str(args.release),
             "--catalog",str(args.catalog),"--prior",str(args.v57_ledger),"--native",str(args.native),"--include-plain",
             "--batch","--jobs",str(args.jobs),"--ids-file",str(file),*g["flags"],"--output",str(full)]
        with (out/f"{name}.log").open("wb") as log:
            subprocess.run(cmd,check=True,stdout=log,stderr=subprocess.STDOUT)
        subprocess.run([sys.executable,str(base/"compact-evidence.py"),str(full),str(small)],check=True)
        groups[name]={"attempted":len(ids),"proof_sha256":pin(small),"cohort_ids_sha256":pin(file)}
    assert pin(args.native)==digest
    data={"score":False,"revision":plan["revision"],"denominator":40514,"native_sha256":digest,
          "lanes":sorted(args.lane),"plan_sha256":pin(args.plan),"profile_runs":groups}
    (out/"replay-index.json").write_text(json.dumps(data,indent=2)+"\n")
if __name__=="__main__":main()
