#!/usr/bin/env python3
"""Check pure Zig authored paint/hit output against the prior offline Chromium capture."""
import hashlib
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parent
orig = (root / "result.json").read_bytes()
assert hashlib.sha256(orig).hexdigest() == "c84db986257b96a4480576e4dd51e848eda9f2be51877287c8e3b40cb019d81d"
reference = json.loads(orig)
rows = (root / "native.tsv").read_text().splitlines()
nodes = ("outer", "inner", "target", "neighbor")
assert len(rows) == len(reference["authored"]) == 4
out = []
for i, (record, line) in enumerate(zip(reference["authored"], rows)):
    sequence, hit, owner, outer, inner, rgb, *fields = line.split()
    assert int(sequence) == i+1
    assert nodes[int(hit)-1] == record["hit_at_65_10"]
    assert int(owner) == (1, 2, 0, 1)[i]
    assert (int(outer), int(inner)) == (320*64, 160*64)
    assert rgb == record["rgb_sha256"]
    n = list(map(int, fields))
    for j, node in enumerate(nodes):
        assert n[4*j:4*j+4] == record["computed"][node]["rect"]
        assert n[16+3*j:16+3*j+3] == list(map(int, re.findall(r"\d+", record["computed"][node]["color"])))
    assert n[-1] == (0 if i==0 else 2)
    out.append({"case": record["case"], "owner_id": int(owner), "hit_id": int(hit), "rgb_sha256": rgb})
print(json.dumps({"matches":out,"reference":reference["chromium"],"prior_capture_reused":True,"scope":"authored lab, no production or WPT credit"},indent=2))
