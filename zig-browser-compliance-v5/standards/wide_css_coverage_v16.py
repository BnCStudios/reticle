"""Reconcile exact wide CSS shards without double-counting scoped suites."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path

from wide_css import REVISION, write_json
from wide_css_batch_v16 import INVENTORY_SHA, N_SHARDS, shard

PASS="both_match_upstream_relationship"


def summarize(paths):
    entries={}
    shards=set()
    groups=defaultdict(Counter)
    native_errors=Counter()
    pin=None
    for path in paths:
        data=path.read_bytes()
        report=json.loads(data)
        current_pin=report["chromium"]
        if pin is None:
            pin=current_pin
        index=report["shard"]["index"]
        if (report["revision"]!=REVISION or current_pin!=pin
                or report["shard"]["count"]!=N_SHARDS or index in shards
                or report["counts"]["eligible"]!=4716
                or len(report["results"])!=report["counts"]["selected"]):
            raise ValueError(f"Incompatible or duplicate shard report: {path.name}")
        if report.get("inventory_sha256",INVENTORY_SHA)!=INVENTORY_SHA:
            raise ValueError("Inventory identity changed.")
        shards.add(index)
        for row in report["results"]:
            url=row["url"]
            if shard(url)!=index or url in entries:
                raise ValueError(f"Case URL in incorrect or duplicate shard: {url}")
            entries[url]=row
            group=row["test"].split("/")[1]
            groups[group]["executed"]+=1
            groups[group][row["paired"]]+=1
            errors={e.get("error") for e in row["zig"].get("details",{}).values() if e.get("error")}
            native_errors.update(errors)
    return {
        "scope":"Unique URLs from entire executed wide CSS shards; not a browser-wide parity percentage.",
        "revision":REVISION,"browser":pin,"inventory_sha256":INVENTORY_SHA,
        "executed_shards":sorted(shards),"not_run_shards":sorted(set(range(N_SHARDS))-shards),
        "eligible":4716,"executed":len(entries),"not_run_eligible":4716-len(entries),
        "chromium":dict(Counter(r["chromium"]["status"] for r in entries.values())),
        "zig":dict(Counter(r["zig"]["status"] for r in entries.values())),
        "paired":dict(Counter(r["paired"] for r in entries.values())),
        "native_error_case_counts":dict(native_errors.most_common()),
        "groups":{k:dict(c) for k,c in sorted(groups.items())},
        "input_report_sha256":{p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in paths},
    }


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--reports",nargs="+",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    if len({x.name for x in a.reports})!=len(a.reports):
        p.error("Report basenames must be unique.")
    report=summarize(a.reports)
    write_json(a.output,report)
    print({k:report[k] for k in ("executed","not_run_eligible","zig","chromium","paired","native_error_case_counts")})
    return 0


if __name__=="__main__":
    raise SystemExit(main())
