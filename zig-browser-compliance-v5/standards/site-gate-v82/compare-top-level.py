#!/usr/bin/env python3
"""Compare the pinned top-level replay lanes; never treat a rejection as a visual match."""
import argparse
from collections import Counter
import json
from pathlib import Path

p=argparse.ArgumentParser(description=__doc__)
p.add_argument('baseline',type=Path)
p.add_argument('candidate',type=Path)
args=p.parse_args()
baseline, candidate = [json.loads(path.read_bytes()) for path in [args.baseline,args.candidate]]
for key in ['schema','original_observations_sha256','chromium_reference','desktop_viewport']:
    assert baseline[key] == candidate[key], key
assert len(baseline['results']) == len(candidate['results']) == 10
scope = ['url','final_url','main_html_bytes','main_html_sha256','chromium_reference_sha256']
rows=[]
for old,new in zip(baseline['results'],candidate['results']):
    for key in scope:
        assert old[key] == new[key], key
    rows.append(dict(url=new['final_url'], baseline=old['desktop'],candidate=new['desktop'],
                     unchanged=old['desktop']==new['desktop']))
print(json.dumps(dict(schema=1,manifest_sha256=baseline['original_observations_sha256'],
    baseline_sha256=baseline['zig_executable_sha256'],candidate_sha256=candidate['zig_executable_sha256'],
    inputs=10,unchanged=sum(r['unchanged'] for r in rows),rows=rows,
    baseline_counts=dict(Counter(r['baseline']['status'] for r in rows)),
    candidate_counts=dict(Counter(r['candidate']['status'] for r in rows))),indent=2))
