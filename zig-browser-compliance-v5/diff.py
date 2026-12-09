"""Compare two validated 500-case evidence files without treating coverage loss as success."""
import argparse
import json
from pathlib import Path
import sys
from report import render

ORDER = {
    None: 0, "zig_contract": 1, "zig_integration": 1,
    "js_reference": 2, "css_reference": 2, "browser_reference": 3,
}

def compare(base, candidate):
    # Use the same structural and count checks as the offline report.
    render(base)
    render(candidate)
    prior={r["id"]:r for r in base["cases"]}
    changes=[]
    for case in candidate["cases"]:
        old=prior[case["id"]]
        state=case["status"]; before=old["status"]
        reasons=[]
        if state=="fail":
            reasons.append("unexpected failure")
        if before=="pass" and state!="pass":
            reasons.append("previously passing check no longer passes")
        if case["feature"] != old["feature"]:
            reasons.append("same ID now represents a different case")
        if ORDER[case["evidence"]] < ORDER[old["evidence"]] or state=="not_run" and before!="not_run":
            reasons.append("reference/execution coverage was lost")
        if reasons or state!=before or case["evidence"]!=old["evidence"]:
            changes.append({"id":case["id"],"before":before,"after":state,
                            "previous_evidence":old["evidence"],"evidence":case["evidence"],
                            "errors":reasons})
    return {"schema":1,"changes":changes,"blocked":sum(bool(c["errors"]) for c in changes)}

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline",type=Path)
    parser.add_argument("candidate",type=Path)
    args=parser.parse_args()
    result=compare(json.loads(args.baseline.read_bytes()),json.loads(args.candidate.read_bytes()))
    print(json.dumps(result,indent=2))
    return int(bool(result["blocked"]))

if __name__=="__main__":
    sys.exit(main())
