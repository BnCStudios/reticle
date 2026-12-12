#!/usr/bin/env python3
"""Verify this Test262 receipt, unchanged original modes and predecessor identity."""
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
assert sha(R/'zig-browser-js-core-v4/src/date_time.zig')==receipt['candidate_leaf_sha256']
assert sha(R/'zig-browser-js-core-v4/src/object_heap.zig')==receipt['candidate_heap_sha256']
prior_receipt=D/receipt['predecessor_relative_path']
assert sha(prior_receipt)==receipt['predecessor_sha256']
prior_dir=prior_receipt.parent
prior_actual=gzip.decompress((prior_dir/'retained-originals.txt.gz').read_bytes()).decode().splitlines()
prior_actual+=(prior_dir/'string-protocol-new-behavior.txt').read_text().splitlines()
prior_actual+=(prior_dir/'string-protocol-previous-capability.txt').read_text().splitlines()
prior_paths=gzip.decompress((D/'retained-originals.txt.gz').read_bytes()).decode().splitlines()
assert sorted(prior_actual)==prior_paths
new=ids('date-utc-new-behavior.txt')
existing=[]
assert all(rows==sorted(set(rows)) for rows in (prior_paths,new,existing))
previous=set(prior_paths)
existing_set=set(existing)
assert (len(prior_paths),len(new),len(existing))==(11721,230,0)
assert not previous.intersection(new+existing) and not set(new).intersection(existing)
matrix=gz('exact-original-modes.json.gz')
assert matrix['score_eligible'] and not matrix['regression']
assert matrix['pin']==receipt['test262_source_commit']
assert matrix['checked_modes']==628 and matrix['selected_paths']==314
assert matrix['candidate_sha256']==receipt['candidate_harness_sha256']
assert matrix['baseline_sha256']==receipt['baseline_harness_sha256']
assert matrix['chrome_sha256']==receipt['chromium_sha256']
assert sorted(matrix['verified_implementation_gains'])==new and sorted(matrix['verified_preexisting'])==existing
raw_score=lambda obs: obs['error_name'] is None and not obs['assertion_failed'] and obs['assertions']>0
probed=defaultdict(list)
for row in matrix['rows']:
    probed[row['path']].append(row)
assert len(probed)==314 and not previous.intersection(probed)
for path in new+existing:
    modes=probed[path]
    assert 1<=len(modes)<=2 and len({x['mode'] for x in modes})==len(modes)
    assert all(raw_score(x['candidate']) and x['chrome']=='pass' for x in modes)
    assert all(raw_score(x['baseline']) for x in modes)==(path in existing_set)
assert sum(len(probed[path]) for path in new)==460
assert sum(len(probed[path]) for path in existing)==0
auth=read('authored.json')
assert len(auth)==13 and sum(a['native']['assertions'] for a in auth.values())==92
assert all(raw_score(a['native']) and a['chromium']=={'count':a['native']['assertions']} for a in auth.values())
limits=read('authority-held.json')
assert len(limits)==8 and all(m['native']['error_name'] in ('UnsupportedSyntax','ScriptThrow') and m['native']['phase']=='runtime' for m in limits.values())
from collections import Counter
assert Counter(p.split('/')[2] for p in new)=={'Date':191,'Object':39}
prior=read(receipt['predecessor_relative_path'])
assert prior['candidate_vm_sha256']==receipt['base_vm_sha256']
assert prior['candidate_harness_sha256']==receipt['baseline_harness_sha256']
retain=read('retention.json')
assert retain['prior_inventory']==len(previous) and retain['selected_paths']==len(previous)
assert not retain['regression'] and retain['raw_mode_changes']==0 and not retain['rows']
assert retain['checked_modes']==receipt['retained_modes']
assert retain['candidate_sha256']==receipt['candidate_harness_sha256']
assert retain['baseline_sha256']==receipt['baseline_harness_sha256']
assert len(previous.union(new,existing))==receipt['pinned_inventory']['js_Test262'][0]==11951
assert receipt['pinned_inventory']['js_Test262'][1]==53832
print("Verified 11,951/53,832 exact inventory: 191 Date and 39 Date-backed Object originals; no baseline credit.")
