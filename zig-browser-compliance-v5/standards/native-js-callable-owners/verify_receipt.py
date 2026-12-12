#!/usr/bin/env python3
"""Verify scoped Test262 receipt hashes, original modes, and non-overlap."""
import gzip
import hashlib
import json
from collections import defaultdict
from pathlib import Path

D=Path(__file__).resolve().parent
R=D.parents[2]
sha=lambda path:hashlib.sha256(path.read_bytes()).hexdigest()
read=lambda name:json.loads((D/name).read_text())
gz=lambda name:json.loads(gzip.decompress((D/name).read_bytes()))
ids=lambda name:(D/name).read_text().splitlines()
receipt=read('receipt.json')
for name,digest in receipt['artifact_sha256'].items():
    assert sha(D/name)==digest, name
assert sha(R/'zig-browser-js-core-v4/src/vm.zig')==receipt['candidate_vm_sha256']
prior_paths=gzip.decompress((D/'retained-originals.txt.gz').read_bytes()).decode().splitlines()
new=ids('callable-new-behavior.txt')
existing=ids('callable-previous-capability.txt')
assert all(rows==sorted(set(rows)) for rows in (prior_paths,new,existing))
previous=set(prior_paths)
existing_set=set(existing)
assert (len(prior_paths),len(new),len(existing))==(10920,37,438)
assert not previous.intersection(new+existing) and not set(new).intersection(existing)
matrix=gz('exact-original-modes.json.gz')
assert matrix['score_eligible'] and not matrix['regression']
assert matrix['pin']==receipt['test262_source_commit']
assert matrix['checked_modes']==2902 and matrix['selected_paths']==1471
assert matrix['candidate_sha256']==receipt['candidate_harness_sha256']
assert sorted(matrix['verified_implementation_gains'])==new and sorted(matrix['verified_preexisting'])==existing
raw_score=lambda obs: obs['error_name'] is None and not obs['assertion_failed'] and obs['assertions']>0
probed=defaultdict(list)
for row in matrix['rows']:
    probed[row['path']].append(row)
assert len(probed)==1471 and not previous.intersection(probed)
for path in new+existing:
    modes=probed[path]
    assert 1<=len(modes)<=2 and len({x['mode'] for x in modes})==len(modes)
    assert all(raw_score(x['candidate']) and x['chrome']=='pass' for x in modes)
    assert all(raw_score(x['baseline']) for x in modes)==(path in existing_set)
retain=read('retention.json')
assert retain['prior_inventory']==len(previous) and retain['selected_paths']==len(previous)
assert not retain['regression'] and retain['raw_mode_changes']==0 and not retain['rows']
assert retain['checked_modes']==receipt['retained_modes']
assert retain['candidate_sha256']==receipt['candidate_harness_sha256']
assert len(previous.union(new,existing))==receipt['pinned_inventory']['js_Test262'][0]==11395
assert receipt['pinned_inventory']['js_Test262'][1]==53832
print("Verified 11,395/53,832 exact inventory: 37 implemented, 438 already-existing now validated.")
