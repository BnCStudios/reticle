"""Verify combined Iterator/Class source and the actual ISO predecessor baseline."""
import shutil
import subprocess
import sys
import tempfile
import collections, gzip, hashlib, json
from pathlib import Path
D=Path(__file__).resolve().parent
R=D.parents[2]
SHA=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
READ=lambda p:json.loads(p.read_text())
GZ=lambda p:json.loads(gzip.decompress(p.read_bytes()))
r=READ(D/'receipt.json')
for label,digest in r['artifact_sha256'].items():
 assert SHA(D/label)==digest,label
src=Path('zig-browser-js-core-v4/src')
area=Path('zig-browser-compliance-v5/standards')
for source,label in (('vm','vm'),('date_time','date_time'),('date_iso','date_iso'),('object_heap','heap')):
 assert SHA(R/src/(source+'.zig'))==r[f'candidate_{label}_sha256'],source
p=D/r['predecessor_relative_path']
assert SHA(p)==r['predecessor_sha256']
before=READ(p)
assert before['candidate_vm_sha256']==r['base_vm_sha256']
assert before['candidate_harness_sha256']==r['baseline_harness_sha256']
utc=p.parent.parent/'native-js-date-utc'
old=gzip.decompress((utc/'retained-originals.txt.gz').read_bytes()).decode().splitlines()
old+=(utc/'date-utc-new-behavior.txt').read_text().splitlines()
old+=(p.parent/'iso-new-behavior.txt').read_text().splitlines()
assert len(old)==len(set(old))==r['retained_originals']
n=(D/'iterator-class-new-behavior.txt').read_text().splitlines()
e=(D/'iterator-class-existing-capability.txt').read_text().splitlines()
assert n==sorted(set(n)) and e==sorted(set(e))
assert len(set(old+n+e))==r['pinned_inventory']['js_Test262'][0]==12065
j=GZ(D/'iterator-original-modes.json.gz'); c=GZ(D/'class-original-modes.json.gz')
assert len(j['newly_passing'])==40 and len(c['newly_passing'])==45
assert sorted(j['newly_passing']+c['newly_passing'])==n
assert sorted(j['prior_passing']+c['prior_passing'])==e
def passes(x):
 return x['error_name'] is None and not x['assertion_failed'] and x['assertions']>0
for kind,h in [('iterator',j),('class',c)]:
 assert not h['lost'] and h['previous_overall']==len(old)
 assert h['pin']==r['test262_source_commit']
 assert h['candidate_sha256']==r['candidate_harness_sha256']
 assert h['baseline_sha256']==r['baseline_harness_sha256']
 assert h['chromium_sha256']==r['chromium_sha256']
 assert [h['selected'],h['modes']]==r['original_subset'][kind]
 rows=collections.defaultdict(list)
 for row in h['rows']:rows[row['path']].append(row)
 assert len(rows)==h['selected'] and sum(map(len,rows.values()))==h['modes']
 for k in h['newly_passing']+h['prior_passing']:
  matched=rows[k]
  assert {i['mode'] for i in matched}=={'sloppy','strict'} and len(matched)==2
  assert all(passes(x['candidate']) and x['chrome']=='pass' for x in matched)
  assert all(passes(x['baseline']) for x in matched)==(k in h['prior_passing'])
retain=READ(D/'retention.json')
assert retain['base_commit']==r['published_source_base']
assert retain['baseline_receipt_sha256']==r['predecessor_sha256']
assert retain['retained_originals']==len(old) and retain['checked_modes']==r['retained_modes']==23669
assert retain['iso_originals']==8 and retain['checked_iso_modes']==16
assert not retain['rows'] and retain['changed_raw_modes']==0
assert retain['candidate_sha256']==r['candidate_harness_sha256'] and retain['baseline_sha256']==r['baseline_harness_sha256']
a=READ(D/'authored.json'); assert len(a)==8 and sum(i['candidate']['assertions'] for i in a.values())==37
assert all(passes(i['candidate']) and i['chrome']=={'hits':i['candidate']['assertions']} for i in a.values())
neg=READ(D/'negative-controls.json'); assert len(neg)==6
rcheck=neg.pop('ordinary_reflect_construct_with_false_and_true_newtarget')
assert rcheck['chrome_assertions']==rcheck['candidate']['assertions']==4 and passes(rcheck['candidate'])
assert all(i['chrome']=='SyntaxError' and i['candidate']['error_name']=='InvalidSyntax' and i['candidate']['phase']=='parse' for i in neg.values())
cross=READ(D/'iso-boundaries.json')
assert (cross['exact'],cross['held'],len(cross['rows']))==(29,22,51)
product=READ(D/'iterator-live-native.json')
assert product['candidate_verified']
assert product['original_sha256']==SHA(D/'iterator-live-authored.html')
assert product['native_rgb_sha256']==product['chromium_rgb_sha256']==r['authored_product_witness']['same_rgb_sha256']
assert product['exact_rgb_geometry']['joined-correctly']==[[0,0,96,24],'rgb(30, 64, 175)']
with tempfile.TemporaryDirectory(prefix='zig-iterator-iso-predecessor-') as temporary:
 root=Path(temporary)
 (root/src).mkdir(parents=True)
 for name in ('vm.zig','date_time.zig','date_iso.zig','object_heap.zig','string_protocol.zig'):
  shutil.copy(R/src/name,root/src/name)
 for name in ('native-js-array-like-wide','native-js-string-protocol','native-js-date-utc','native-js-date-iso'):
  shutil.copytree(R/area/name,root/area/name)
 reverse=gzip.decompress((D/'iso-to-iterator-source.patch.gz').read_bytes())
 subprocess.run(['git','apply','--reverse','--whitespace=error'],input=reverse,cwd=root,check=True)
 subprocess.run([sys.executable,str(root/area/'native-js-date-iso/verify_receipt.py')],check=True)
print('Combined ISO + Iterator verified: 12,065/53,832, 85 implementation gains, 21 already existing, 11,959 retained.')
