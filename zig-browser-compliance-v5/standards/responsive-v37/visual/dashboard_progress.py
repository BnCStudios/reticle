"""Compare replay refusal progress without treating partial CSS as a render."""
import argparse
import json
from pathlib import Path
import re

GATE=re.compile(r"normalized rule (\d+), byte (\d+): (\w+)")
PROGRESS=re.compile(r"(\d+) rules admitted \((\d+) exact compact\), (\d+) proven absent; (\d+) of (\d+) projected")

def classify(row):
    gate=GATE.search(row["stderr"])
    found=PROGRESS.search(row["stderr"])
    out={key:row[key] for key in ("exit","stdout_bytes","stderr")}
    if row["exit"]:
        if row["exit"]!=1 or row["stdout_bytes"]!=0:
            raise ValueError("Dashboard failure was not atomic")
        out["disposition"]="atomic-refusal"
    else:
        if row["stdout_bytes"]<=0:
            raise ValueError("Dashboard success did not emit frame")
        out["disposition"]="frame-emitted-not-parity"
    if gate:
        out["normalized_rule"],out["byte_offset"]=map(int,gate.groups()[:2])
        out["reason"]=gate[3]
    if found:
        for key,value in zip(("admitted","exact_compact","proven_absent","retained_custom","projected_custom"),found.groups(),strict=True):
            out[key]=int(value)
    return out

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("baseline",type=Path);p.add_argument("current",type=Path);p.add_argument("output",type=Path)
    a=p.parse_args()
    old,new=(json.loads(path.read_text()) for path in (a.baseline,a.current))
    if old["resources"]!=new["resources"]:
        raise ValueError("Bootstrap resource checksums changed")
    pairs=[]
    for i,j in zip(old["results"],new["results"],strict=True):
        if any(i[k]!=j[k] for k in ("mode","motion","requests")):
            raise ValueError("Dashboard mode or requested resources changed")
        before,after=map(classify,(i,j))
        pairs.append({"mode":j["mode"],"motion":j["motion"],"baseline":before,"current":after,
                      "additional_admitted_before_refusal":
                        after["admitted"]-before["admitted"] if "admitted" in before and "admitted" in after else None})
    report={"resource_sha256":new["resources"],"baseline_native_sha256":old["native_sha256"],
            "current_native_sha256":new["native_sha256"],"pairs":pairs}
    a.output.write_text(json.dumps(report,indent=2)+"\n")

if __name__=="__main__":
    main()
