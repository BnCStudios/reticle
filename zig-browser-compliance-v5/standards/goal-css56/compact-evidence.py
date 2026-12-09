#!/usr/bin/env python3
"""Retain all genuine comparison rows and aggregate non-admission outcomes."""
import argparse,gzip,json,hashlib,collections
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
p.add_argument("source",type=Path);p.add_argument("output",type=Path);a=p.parse_args()
raw=a.source.read_bytes()
report=json.loads(gzip.decompress(raw) if a.source.suffix==".gz" else raw)
rows=report.pop("results")
captured=[r for r in rows if r["disposition"]!="native_refused"]
assert all("native" in r and "chromium" in r for r in captured)
assert len(captured)+sum(r["disposition"]=="native_refused" for r in rows)==len(rows)
assert {r["url"] for r in captured if r["disposition"]=="both_match_upstream_relationship"}==set(report["new_verified_ids"])
report.update(
    full_report_sha256=hashlib.sha256(raw).hexdigest(),
    total_cases=len(rows),actual_comparison_rows=len(captured),
    native_refusal_endpoints=collections.Counter(v for r in rows if r["disposition"]=="native_refused" for v in r["preflight"].values() if v!="admitted"),
    results=captured)
a.output.write_bytes(gzip.compress((json.dumps(report,sort_keys=True,separators=(",",":"))+"\n").encode(),mtime=0))
