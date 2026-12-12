"""Verify recovered class reference receipt and recursively verify exact published predecessors."""
import collections, gzip, hashlib, json, shutil, subprocess, sys, tempfile
from pathlib import Path
D=Path(__file__).resolve().parent
R=D.parents[2]
S=Path('zig-browser-js-core-v4/src')
A=Path('zig-browser-compliance-v5/standards')
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
jsonf=lambda p:json.loads(p.read_text())
gz=lambda p:json.loads(gzip.decompress(p.read_bytes()))
receipt=jsonf(D/'receipt.json')
for f,sig in receipt['artifact_sha256'].items():assert sha(D/f)==sig,f
assert receipt['published_source_base']=='bd25759d1e0cb0a6d20916a51b9b6f97ce591ee2'
assert sha(R/S/'vm.zig')==receipt['candidate_vm_sha256']=='2dae549fb3655f18ce6ea3dbe7e4ce21cfe961205be1feaf1b11d424bbc118c3'
prior_file=D/receipt['predecessor_relative_path']
assert sha(prior_file)==receipt['predecessor_sha256']
prior=jsonf(prior_file)
assert prior['candidate_vm_sha256']==receipt['base_vm_sha256']
p=jsonf(D/'recovered-provenance.json')
assert p['baseline_vm_sha256']==receipt['base_vm_sha256'] and p['candidate_vm_sha256']==receipt['candidate_vm_sha256']
assert p['published_wave399_harness_sha256']==receipt['published_predecessor_harness_sha256']==prior['candidate_harness_sha256']
assert p['baseline_sha256']==receipt['baseline_harness_sha256'] and p['candidate_sha256']==receipt['candidate_harness_sha256']
assert p['flags']==['-O','ReleaseSafe','-fno-llvm','-fno-lld','-fstrip'] and p['zig_version']=='0.17.1'
assert p['drift']==0 and not p['mismatches'] and sum(p['matched_modes'].values())==receipt['baseline_behavioral_bridge_modes']==816
assert p['modules_manifest_sha256']=={label:sha(D/(label+'-modules.sha256')) for label in ('baseline','candidate')}
as_modules=lambda f:dict((x.split()[1],x.split()[0]) for x in (D/f).read_text().splitlines())
prev_mod=as_modules('baseline-modules.sha256')
this_mod=as_modules('candidate-modules.sha256')
assert set(prev_mod)==set(this_mod)
assert {k for k in prev_mod if prev_mod[k]!=this_mod[k]}=={'vm.zig'}
assert all(sha(R/S/k)==this_mod[k] for k in this_mod)
utc=prior_file.parent.parent/'native-js-date-utc'
iso=prior_file.parent.parent/'native-js-date-iso'
old=gzip.decompress((utc/'retained-originals.txt.gz').read_bytes()).decode().splitlines()
for place,leaf in ((utc,'date-utc-new-behavior.txt'),(iso,'iso-new-behavior.txt'),
                   (prior_file.parent,'iterator-class-new-behavior.txt'),
                   (prior_file.parent,'iterator-class-existing-capability.txt')):
 old+=(place/leaf).read_text().splitlines()
new=(D/'static-class-new-behavior.txt').read_text().splitlines()
assert len(old)==len(set(old))==12065 and new==sorted(set(new)) and len(new)==91 and not set(old).intersection(new)
assert receipt['pinned_inventory']['js_Test262']==[len(old)+len(new),53832]
q=gz(D/'exact-original-modes.json.gz')
retain=jsonf(D/'retention.json')
assert q['pin']==retain['pin']==receipt['test262_source_commit']
assert q['baseline_sha256']==retain['baseline_sha256']==receipt['baseline_harness_sha256']
assert q['candidate_sha256']==retain['candidate_sha256']==receipt['candidate_harness_sha256']
assert q['chromium_sha256']==receipt['chromium_sha256']
assert (q['selected'],q['mode_count'])==(117,234) and sorted(q['newly_passing'])==new
assert not q['prior_passing'] and not q['lost']
assert (retain['retained_originals'],retain['mode_count'],retain['latest_stock_modes'])==(12065,23881,212)
assert retain['raw_mode_changes']==0 and not retain['differences']
def pass_native(r):return not r['error_name'] and not r['assertion_failed'] and r['assertions']>0
group=collections.defaultdict(list)
for row in q['rows']:group[row['path']].append(row)
assert len(group)==117 and sum(map(len,group.values()))==234
for k in new:
 modes=group[k]
 assert len(modes)==2 and {m['mode'] for m in modes}=={'strict','sloppy'}
 assert all(pass_native(m['candidate']) and m['chrome']=='pass' for m in modes)
 assert not all(pass_native(m['baseline']) for m in modes)
a=jsonf(D/'authored.json')
assert len(a['authored'])==12 and len(a['holds'])==4 and sum(x['native']['assertions'] for x in a['authored'].values())==73
assert all(pass_native(x['native']) and x['chrome']=={'hits':x['native']['assertions']} for x in a['authored'].values())
with tempfile.TemporaryDirectory(prefix='zig-class-reference-predecessor-') as tmp:
 w=Path(tmp)
 (w/S).mkdir(parents=True)
 for f in R.joinpath(S).glob('*.zig'):shutil.copyfile(f,w/S/f.name)
 for label in ('native-js-array-like-wide','native-js-string-protocol','native-js-date-utc','native-js-date-iso','native-js-iterator-class'):
  shutil.copytree(R/A/label,w/A/label)
 rollback=gzip.decompress((D/'iterator-to-static-source.patch.gz').read_bytes())
 subprocess.run(['git','apply','--reverse','--whitespace=error'],input=rollback,cwd=w,check=True)
 assert sha(w/S/'vm.zig')==receipt['base_vm_sha256']
 subprocess.run([sys.executable,str(w/A/'native-js-iterator-class/verify_receipt.py')],check=True)
print('Verified 12,156/53,832: 91 genuine static reference originals, 12,065 prior unchanged, rebuilt executable bridge 816 raw modes.')
