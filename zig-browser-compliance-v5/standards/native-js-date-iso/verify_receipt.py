"""Verify exact ISO Date current receipts and restore the prior Date source for its verifier."""
import gzip
import json
from collections import defaultdict
from hashlib import sha256
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

D = Path(__file__).resolve().parent
R = D.parents[2]
SRC = Path('zig-browser-js-core-v4/src')
AREA = Path('zig-browser-compliance-v5/standards')
sha = lambda p: sha256(p.read_bytes()).hexdigest()
read = lambda p: json.loads(p.read_text())
receipt = read(D/'receipt.json')
for name, digest in receipt['artifact_sha256'].items():
    assert sha(D/name) == digest, name
for name, label in (('vm', 'vm'), ('object_heap', 'heap'), ('date_time', 'date_time'), ('date_iso', 'iso')):
    assert sha(R/SRC/(name+'.zig')) == receipt[f'candidate_{label}_sha256'], name
prior_path = D/receipt['predecessor_relative_path']
assert sha(prior_path) == receipt['predecessor_sha256']
prior = read(prior_path)
assert prior['candidate_vm_sha256'] == receipt['base_vm_sha256']
assert prior['candidate_harness_sha256'] == receipt['baseline_harness_sha256']
ids = gzip.decompress((prior_path.parent/'retained-originals.txt.gz').read_bytes()).decode().splitlines()
ids += (prior_path.parent/'date-utc-new-behavior.txt').read_text().splitlines()
new = (D/'iso-new-behavior.txt').read_text().splitlines()
assert len(ids) == len(set(ids)) == receipt['prior_originals'] == 11951
assert new == sorted(set(new)) and len(new) == 8 and not set(ids).intersection(new)
proof = json.loads(gzip.decompress((D/'exact-original-modes.json.gz').read_bytes()))
retain = read(D/'retention.json')
assert proof['score_eligible'] and not proof['regression'] and not retain['regression']
assert retain['raw_mode_changes'] == 0 and not retain['rows']
assert proof['pin'] == retain['pin'] == receipt['test262_source_commit']
assert proof['checked_modes'] == 42 and proof['selected_paths'] == 21
assert retain['checked_modes'] == receipt['retained_modes'] == 23653 and retain['selected_paths'] == len(ids)
assert proof['candidate_sha256'] == retain['candidate_sha256'] == receipt['candidate_harness_sha256']
assert proof['baseline_sha256'] == retain['baseline_sha256'] == receipt['baseline_harness_sha256']
assert proof['chrome_sha256'] == receipt['chromium_sha256']
assert sorted(proof['verified_implementation_gains']) == new and not proof['verified_preexisting']
def pass_native(x):
    return x['error_name'] is None and not x['assertion_failed'] and x['assertions'] > 0
rows = defaultdict(list)
for row in proof['rows']:
    rows[row['path']].append(row)
assert len(rows) == 21 and not set(ids).intersection(rows)
for path in new:
    assert {row['mode'] for row in rows[path]} == {'sloppy', 'strict'}
    assert all(pass_native(x['candidate']) and x['chrome'] == 'pass' for x in rows[path])
    assert not all(pass_native(x['baseline']) for x in rows[path])
assert receipt['implemented_behavior'] == {'originals': 8, 'modes': 16, 'by_family': {'Date': 8}}
assert receipt['pinned_inventory']['js_Test262'] == [len(ids)+len(new),53832]
auth = read(D/'authored.json')
assert len(auth) == 7 and sum(a['native']['assertions'] for a in auth.values()) == 50
assert all(pass_native(a['native']) and a['chromium'] == {'count':a['native']['assertions']} for a in auth.values())
held = read(D/'scope-held.json')
assert len(held) == 10 and all(x['native']['error_name'] == 'UnsupportedSyntax' for x in held.values())
boundary = read(D/'boundary-native.json')
assert (boundary['exact'], boundary['held'], len(boundary['rows'])) == (29,22,51)
for row in boundary['rows']:
    assert set(row['native']) == {'parse', 'constructed'}
    if row['scope'] == 'agreed':
        assert row['same_in_both_chromium_contexts'] and all(pass_native(x) for x in row['native'].values())
    else:
        assert row['scope'] == 'held'
        assert all(x['error_name']=='UnsupportedSyntax' and x['assertions']==0 for x in row['native'].values())
with tempfile.TemporaryDirectory(prefix='zig-iso-predecessor-') as temporary:
    root = Path(temporary)
    (root/SRC).mkdir(parents=True)
    for name in ('vm.zig', 'date_time.zig', 'date_iso.zig', 'object_heap.zig', 'string_protocol.zig'):
        shutil.copy(R/SRC/name, root/SRC/name)
    for name in ('native-js-array-like-wide', 'native-js-string-protocol', 'native-js-date-utc'):
        shutil.copytree(R/AREA/name, root/AREA/name)
    reverse = gzip.decompress((D/'date-utc-to-iso-source.patch.gz').read_bytes())
    subprocess.run(['git','apply','--reverse'], input=reverse, cwd=root, check=True)
    subprocess.run([sys.executable, str(root/AREA/'native-js-date-utc/verify_stack.py')], check=True)
print('Verified 11,959/53,832, including 8 new ISO Date originals in 16 modes.')
