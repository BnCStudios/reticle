#!/usr/bin/env python3
"""Compact stock static ledger without changing the surviving native/reference proof."""
import argparse
from collections import Counter
import gzip,json
from hashlib import sha256
from pathlib import Path

a=argparse.ArgumentParser(description=__doc__)
a.add_argument("source",type=Path)
a.add_argument("destination",type=Path)
p=a.parse_args()
raw=p.source.read_bytes()
q=json.loads(gzip.decompress(raw) if p.source.suffix==".gz" else raw)
assert q["catalog_schema"]==2 and q["denominator"]==40514
rows=q["results"]
assert len(rows)==len({r["url"] for r in rows})
assert q["dispositions"]==Counter(r["disposition"] for r in rows)
winners={r["url"] for r in rows if r["disposition"]=="both_match_upstream_relationship"}
assert winners==set(q["new_verified_ids"])
screening=Counter()
proofs=[]
for r in rows:
    for k,v in r["preflight"].items():screening[f"{k}:{v}"]+=1
    if "native" in r or "chromium" in r:proofs.append(r)
assert winners<={r["url"] for r in proofs}
q.update(results=proofs,total_cases=len(rows),actual_two_engine_comparisons=sum("chromium" in r for r in proofs),
         preflight_endpoint_tally=screening,unabridged_report_sha256=sha256(raw).hexdigest())
encoded=(json.dumps(q,sort_keys=True,separators=(",",":"))+"\n").encode()
p.destination.write_bytes(gzip.compress(encoded,mtime=0) if p.destination.suffix==".gz" else encoded)
