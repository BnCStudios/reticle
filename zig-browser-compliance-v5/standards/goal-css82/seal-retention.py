"""Seal native-only, same-envelope retention diagnostics against a baseline."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path

def canonical(value):
    return (json.dumps(value,sort_keys=True,separators=(",",":"))+"\n").encode()

def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("baseline","candidate","output"):
        p.add_argument("--"+key,type=Path,required=True)
    a=p.parse_args()
    summary={}
    for kind in ("specified","computed"):
        name=kind+"-candidate.json.gz"
        before,after=[json.load(gzip.open(directory/name)) for directory in (a.baseline,a.candidate)]
        assert all(before[k]==after[k] for k in ("prior_sha256","revision","denominator","chromium_sha256"))
        assert not before["new_verified_ids"] and not after["new_verified_ids"]
        rows=[]
        for l,r in zip(before["results"],after["results"],strict=True):
            keys=["id","sha256","blob","calls","properties"]
            assert all(l[k]==r[k] for k in keys)
            assert l["fresh_chromium"]==r["fresh_chromium"]=={"status":"not_run"}
            observation,status,complete=("live","status","native_complete") if kind=="specified" else ("live_native","live_status","live_complete")
            assert l[observation]==r[observation] and l[status]==r[status] and l[complete]==r[complete],l["id"]
            rows.append({"id":l["id"],"sha256":l["sha256"],"blob":l["blob"],"calls":len(l["calls"]),
                         "native_complete":r[complete],"observation_sha256":sha(canonical(r[observation]))})
        summary[kind]={"baseline_sha256":before["native_sha256"],"candidate_sha256":after["native_sha256"],"count":len(rows),
                       "case_calls":sum(row["calls"] for row in rows),"unchanged":len(rows),"fixtures":rows}
    report={"revision":before["revision"],"denominator":before["denominator"],"prior_sha256":before["prior_sha256"],
            "scope":"same closed envelope over already credited original WPT variants; native-only diagnostics, no independent Chromium retention rerun",
            "results":summary}
    a.output.write_bytes(gzip.compress(canonical(report),mtime=0))

if __name__=="__main__":
    main()
