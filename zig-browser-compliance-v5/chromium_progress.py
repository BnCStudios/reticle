"""Prove improvement against the same Chromium build, fixture IDs and references."""
from __future__ import annotations
import argparse
import json
from pathlib import Path
import sys
from collections import Counter

def compare(baseline, candidate):
    b=baseline.get("browser")
    c=candidate.get("browser")
    if not b or c!=b or baseline.get("target")!="Chromium" or candidate.get("target")!="Chromium":
        raise ValueError("Comparison requires the same verified Chromium version and launcher.")
    old={r["id"]:r for r in baseline["cases"]}
    new={r["id"]:r for r in candidate["cases"]}
    if len(old)!=len(baseline["cases"]) or len(new)!=len(candidate["cases"]) or set(old)!=set(new):
        raise ValueError("Comparison requires identical, unique case IDs.")
    rows=[]
    kinds={"pass","fail","not_run"}
    for key,left in old.items():
        right=new[key]
        if any(left.get(k)!=right.get(k) for k in ("lane","feature")) or left["status"] not in kinds or right["status"] not in kinds:
            raise ValueError(f"Case changed or status invalid: {key}.")
        if left["status"]=="not_run" or right["status"]=="not_run":
            raise ValueError(f"Both reports must have genuinely paired results: {key}.")
        if "chromium" not in left or "chromium" not in right or left["chromium"]!=right["chromium"]:
            raise ValueError(f"Changed Chromium result: {key}.")
        label=("fixed" if left["status"]=="fail" else "kept") if right["status"]=="pass" else (
            "regressed" if left["status"]=="pass" else "still_differs")
        rows.append({"id":key,"lane":left["lane"],"feature":left["feature"],"change":label})
    tally=Counter(x["change"] for x in rows)
    return {"schema":1,"browser":b,"total":len(rows),"old_matches":tally["kept"]+tally["regressed"],
            "new_matches":tally["kept"]+tally["fixed"],"fixed":tally["fixed"],"remaining":tally["still_differs"],
            "regressions":tally["regressed"],"count_by_lane":{
                lane:dict(Counter(row["change"] for row in rows if row["lane"]==lane))
                for lane in ("html","css","javascript")},"cases":rows}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("baseline",type=Path); p.add_argument("candidate",type=Path)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    result=compare(json.loads(a.baseline.read_bytes()),json.loads(a.candidate.read_bytes()))
    a.output.write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print({k:result[k] for k in ("total","old_matches","new_matches","fixed","remaining","regressions")})
    return int(bool(result["regressions"]))

if __name__=="__main__":
    sys.exit(main())
