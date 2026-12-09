"""Separate exact-case engine regressions from expansion of the reference roster."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path

PASS="both_match_upstream_relationship"
def read(path):
    raw=path.read_bytes()
    return json.loads(raw),sha256(raw).hexdigest()
def main():
    p=argparse.ArgumentParser(description=__doc__)
    for opt in ("previous-default","previous-extra","current","output"):
        p.add_argument("--"+opt,type=Path,required=True)
    a=p.parse_args()
    p0,p0sum=read(a.previous_default)
    pe,pesum=read(a.previous_extra)
    p1,p1sum=read(a.current)
    assert p0["wpt_revision"]==p1["wpt_revision"]==pe["revision"]
    assert p0["inventory_sha256"]==p1["inventory_sha256"]==pe["inventory_sha256"]
    assert p0["chromium_sha256"]==p1["chromium_sha256"]==pe["chromium"]["sha256"]
    prior={r["url"]:r for r in p0["results"]}
    old_extra={r["url"]:r for r in pe["results"]}
    current={r["url"]:r for r in p1["results"]}
    assert len(prior)==len(current)==4716 and prior.keys()==current.keys() and old_extra.keys()<=prior.keys()
    rows=[]
    for key,now in current.items():
        old=old_extra.get(key,prior[key])
        for f in ("test","reference","operator","test_blob","reference_blob"):
            assert old[f]==now[f],(key,f)
        if old["chromium"]["status"]!="not_run":
            assert old["chromium"]==now["chromium"],key
        rows.append(dict(case=key,before=old["zig"]["status"],after=now["zig"]["status"],
                         old_paired=old["paired"],new_paired=now["paired"],
                         added_reference=old["chromium"]["status"]=="not_run" and now["chromium"]["status"]!="not_run"))
    changed=[r for r in rows if r["before"]!=r["after"]]
    lost=[r["case"] for r in rows if r["old_paired"]==PASS and r["new_paired"]!=PASS]
    report=dict(scope="Sealed default CSS reftests; do not pool opt-in body results",
                cases=len(rows),native_status=dict(Counter(r["after"] for r in rows)),
                added_reference=sum(r["added_reference"] for r in rows),
                previous_paired=sum(r["old_paired"]==PASS for r in rows),
                current_paired=sum(r["new_paired"]==PASS for r in rows),
                pairs_from_new_reference=sum(r["new_paired"]==PASS and r["added_reference"] for r in rows),
                missing_reference=p1["summary"]["without_reference"],native_disposition_changes=changed,
                lost=lost,previous_report_sha256=p0sum,previous_extra_sha256=pesum,current_report_sha256=p1sum)
    a.output.write_text(json.dumps(report,indent=2)+"\n")
    print(json.dumps({k:v for k,v in report.items() if k!="native_disposition_changes"}))
    return int(bool(lost or report["native_status"].get("error")))
if __name__=="__main__":
    raise SystemExit(main())
