"""Verify the member-update receipt, exact Chromium observations, and predecessor source."""
import collections,gzip,hashlib,json,shutil,subprocess,sys,tempfile
from pathlib import Path
D=Path(__file__).resolve().parent
R=D.parents[2]
S=Path('zig-browser-js-core-v4/src');A=Path('zig-browser-compliance-v5/standards')
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
rd=lambda p:json.loads(p.read_text())
gz=lambda p:json.loads(gzip.decompress(p.read_bytes()))
r=rd(D/'receipt.json')
for f,h in r['artifact_sha256'].items():assert sha(D/f)==h,f
assert sha(R/S/'vm.zig')==r['candidate_vm_sha256']
p=D/r['predecessor_relative_path']; old=rd(p)
assert sha(p)==r['predecessor_sha256'] and old['candidate_vm_sha256']==r['base_vm_sha256']
assert old['candidate_harness_sha256']==r['published_predecessor_harness_sha256']
prev={row.split()[1]:row.split()[0] for row in (D/'baseline-modules.sha256').read_text().splitlines()}
new={row.split()[1]:row.split()[0] for row in (D/'candidate-modules.sha256').read_text().splitlines()}
assert set(prev)==set(new) and {x for x in prev if prev[x]!=new[x]}=={'vm.zig'}
assert all(sha(R/S/f)==h for f,h in new.items())
score=A/'native-js-date-utc'
utc=R/score
iso=R/A/'native-js-date-iso'
itr=R/A/'native-js-iterator-class'
previous=gzip.decompress((utc/'retained-originals.txt.gz').read_bytes()).decode().splitlines()
for d,f in [(utc,'date-utc-new-behavior.txt'),(iso,'iso-new-behavior.txt'),(itr,'iterator-class-new-behavior.txt'),(itr,'iterator-class-existing-capability.txt'),(p.parent,'static-class-new-behavior.txt')]:previous+=(d/f).read_text().splitlines()
new_ids=(D/'member-update-new-behavior.txt').read_text().splitlines()
assert len(previous)==len(set(previous))==12156 and new_ids==sorted(set(new_ids)) and len(new_ids)==16 and not set(previous).intersection(new_ids)
assert r['pinned_inventory']['js_Test262']==[len(previous)+len(new_ids),53832]
scope=gz(D/'exact-original-modes.json.gz')
bridge=gz(D/'rebuilt-baseline-modes.json.gz')
ret=rd(D/'retention.json')
assert scope['pin']==bridge['pin']==ret['pin']==r['test262_source_commit']
assert scope['baseline_sha256']==bridge['baseline_sha256']==ret['baseline_sha256']==r['baseline_harness_sha256']
assert scope['candidate_sha256']==bridge['candidate_sha256']==ret['candidate_sha256']==r['candidate_harness_sha256']
assert scope['chromium_sha256']==r['chromium_sha256']
assert bridge['published_modes']==782 and bridge['superseded_changes']==174 and not bridge['changes']
assert bridge['static_receipt_sha256']==r['predecessor_sha256'] and bridge['static_vm_sha256']==r['base_vm_sha256']
assert (ret['selected'],ret['modes'],ret['latest_exact_stock_modes'])==(12156,24063,394)
assert ret['raw_changes']==0 and not ret['differences']
assert (scope['selected'],scope['modes'])==(104,170) and scope['positive_new']==new_ids
assert not scope['positive_existing'] and not scope['positive_lost'] and not scope['parse_negative_newly_exact'] and not scope['parse_negative_lost']
assert len(scope['parse_negative_exact'])==30 and scope['parse_negative_exact']==scope['parse_negative_preexisting']
assert len(scope['parse_negative_vm_refused'])==4
def pass_native(o):return o is not None and o['error_name'] is None and not o['assertion_failed'] and o['assertions']>0
g=collections.defaultdict(list)
for row in scope['rows']:g[row['path']].append(row)
assert len(g)==104 and sum(map(len,g.values()))==170
stock=rd(D/'chromium-classic-modes.json')
assert len(stock['rows'])==170 and not stock['eval_classic_disagreements']
classic={(x['path'],x['mode']):x for x in stock['rows']}
for k in new_ids:
 rows=g[k]
 assert len(rows)==2 and {m['mode'] for m in rows}=={'strict','sloppy'}
 assert all(m['chromium']=='pass' and not m['negative'] and pass_native(m['candidate']) for m in rows)
 assert not all(pass_native(m['baseline']) for m in rows)
 assert all(classic[(k,m['mode'])]['direct_succeeded_for_this_mode'] and classic[(k,m['mode'])]['source_sha256']==m['source_sha256'] for m in rows)
author=rd(D/'authored.json')
assert len(author)==10 and sum(x['candidate']['assertions'] for x in author.values())==41
assert all(pass_native(x['candidate']) and x['chrome']=={'hits':x['candidate']['assertions']} for x in author.values())
conflict=rd(D/'computed-key-spec-conflict.json')
assert len(conflict)==8 and len({x['path'] for x in conflict})==4 and not set(new_ids).intersection(x['path'] for x in conflict)
assert all(x['native']['assertion_failed'] and x['chrome_classic_script']['errors'][0]['className']=='Test262Error' for x in conflict)
with tempfile.TemporaryDirectory(prefix='zig-update-static-predecessor-') as work:
 t=Path(work)
 (t/S).mkdir(parents=True)
 for f in (R/S).glob('*.zig'):shutil.copyfile(f,t/S/f.name)
 for n in ('native-js-array-like-wide','native-js-string-protocol','native-js-date-utc','native-js-date-iso','native-js-iterator-class','native-js-class-static-reference'):
  shutil.copytree(R/A/n,t/A/n)
 reverse=gzip.decompress((D/'static-to-member-update.patch.gz').read_bytes())
 subprocess.run(['git','apply','--reverse','--whitespace=error'],input=reverse,cwd=t,check=True)
 assert sha(t/S/'vm.zig')==r['base_vm_sha256']
 subprocess.run([sys.executable,str(t/A/'native-js-class-static-reference/verify_receipt.py')],check=True)
print('Verified 12,172/53,832: 16 actual new update originals, 12,156 retained; four explicit Chromium/Test262 conflicts not scored.')
