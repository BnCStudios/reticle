"""Seal strict official CSSOM CSS credits without double counting."""
import argparse
from collections import Counter
import gzip
import hashlib
import json
from pathlib import Path

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def main():
    arg=argparse.ArgumentParser(description=__doc__)
    for name in ("prior","baseline","candidate","output"):
        arg.add_argument("--"+name,type=Path,required=True)
    a=arg.parse_args()
    old=json.loads(a.prior.read_bytes())
    pin=digest(a.prior)
    assert old["denominator"]==40514 and old["verified"]==2576 and pin=="05290f2db0cb9eb885c4fc9d0795c1f269d0175a54c3930c22974b0eabf60193"
    before=set(old["verified_urls"])
    assert len(before)==old["verified"]
    lane={}; proof={}; new=[]
    for kind in ("specified","computed"):
        name=f"{kind}-candidate.json.gz"
        base_path=a.baseline/name; candidate_path=a.candidate/name
        baseline,candidate=[json.load(gzip.open(f)) for f in (base_path,candidate_path)]
        for report in (baseline,candidate):
            assert report["prior_sha256"]==pin and report["denominator"]==old["denominator"]
            assert report["revision"]==old["revision"] and report["inventory_sha256"]==old["inventory_sha256"] and report["chromium_sha256"]==old["chromium_sha256"]
        prior={r["id"]:r for r in baseline["results"]}
        wins=set(candidate["new_verified_ids"])
        assert not (wins&before) and set(prior)=={r["id"] for r in candidate["results"]}
        complete,status=("native_complete","status") if kind=="specified" else ("live_complete","live_status")
        counts=Counter()
        for row in candidate["results"]:
            previous=prior[row["id"]]
            assert all(row[k]==previous[k] for k in ("path","blob","sha256","calls","properties","helpers","matrix_projection"))
            if row["id"] not in wins:
                continue
            ref=row["fresh_chromium"]
            assert ref["status"]=="match" and ref["complete_names"] and ref["all_requests_expected"] and ref["harness_status"]==0
            assert not row.get("credit_withheld") and row[complete]
            delta="new_native_implementation" if not previous[complete] else "existing_behavior_newly_measured"
            counts[delta]+=1
            new.append({"id":row["id"],"kind":kind,"delta":delta,
                        "matrix_projection":row["matrix_projection"],"assertions":len(row["calls"]),
                        "baseline_verdicts":previous[status], "candidate_verdicts":row[status],
                        "source_git_blob":row["blob"],"source_sha256":row["sha256"]})
        lane[kind]={"selected":len(prior),"native_complete":sum(r[complete] for r in candidate["results"]),
                    "scored":len(wins),"delta":dict(counts)}
        proof[kind]={"baseline_native_only":digest(base_path),"candidate_pinned_dual_engine":digest(candidate_path)}
    ids={x["id"] for x in new}
    assert len(ids)==len(new)
    all_ids=sorted(before|ids)
    ledger={"revision":old["revision"],"denominator":old["denominator"],"prior_sha256":pin,
            "inventory_sha256":old["inventory_sha256"],"chromium_sha256":old["chromium_sha256"],
            "previous":len(before),"added":len(ids),"verified":len(all_ids),
            "pct":len(all_ids)*100/old["denominator"],"stage_counts":lane,"proof_sha256":proof,"verified_urls":all_ids,
            "added_by_lane":{"typed-cssom":sorted(x["id"] for x in new if x["delta"]=="new_native_implementation"),
                             "new-cssom-measurement":sorted(x["id"] for x in new if x["delta"]=="existing_behavior_newly_measured")},
            "new_winning_observations":sorted(new,key=lambda r:r["id"])}
    (a.output/"release-css-progress.json").write_text(json.dumps(ledger,sort_keys=True,indent=2)+"\n")
    (a.output/"exact-new-ids.txt").write_text("".join(x+"\n" for x in sorted(ids)))
    print(json.dumps({"lanes":lane,"official_assertions":sum(r["assertions"] for r in new),"total":len(all_ids),"pct":ledger["pct"]},sort_keys=True))

if __name__=="__main__":
    main()
