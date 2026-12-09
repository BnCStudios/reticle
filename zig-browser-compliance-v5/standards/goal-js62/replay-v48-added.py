"""Re-execute all official v48 additions (excluding adapter self-tests)."""
import hashlib,json,os,subprocess,sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
root,standards,out=map(Path,sys.argv[1:4])
sys.path.insert(0,str(standards/'goal-v48'))
sys.path.insert(0,str(standards))
from wide_js import all_blobs,inventory,PIN
from importlib.util import spec_from_file_location,module_from_spec
def loadmod(name,path):
 spec=spec_from_file_location(name,path)
 m=module_from_spec(spec)
 spec.loader.exec_module(m)
 return m
seal=loadmod('seal',standards/'goal-v48/seal-js-progress.py')
sys.path.insert(0,str(standards/'goal-v43'))
v43=loadmod('verify43',standards/'goal-v43/verify_progress.py')
folders=standards/'goal-v48'
def h(x):return hashlib.sha256(x).hexdigest()
def read(p):return json.loads(p.read_bytes())
old_full=seal.prior_ids()
source_report=folders/'release-js-progress-no-harness.json'
progress=read(source_report)
excluded=set(progress['excluded_harness_self_tests'])
assert progress['pin']==PIN and progress['verified']==5384
assert len(old_full-excluded)==5009
queue=[]
new=set()
tree=dict(inventory(root/'wide-test262-source'))
repo=root/'wide-test262-source'
shell_include=subprocess.check_output(['git','-C',str(repo),'show',PIN+':harness/sm/non262-JSON-shell.js'],env={**os.environ,'GIT_NO_LAZY_FETCH':'1'},timeout=6)
proofs={}
for filename,block in progress['lanes'].items():
 p=folders/filename
 assert h(p.read_bytes())==block['report_sha256']
 d=read(p)
 keys=set(block['added_ids'])
 assert len(keys)==block['added'] and not (new|excluded|old_full) & keys
 assert d['pin']==PIN and keys <=set(d['verified_ids'])
 new.update(keys)
 raw={name:(oid,source) for name,oid,source in all_blobs(repo,[(n,tree[n]) for n in sorted(keys)])}
 modes={}
 for row in d['results']:
  name=row['path']
  if name not in keys:continue
  meta=d['admitted_details'][name]
  oid,source=raw[name]
  if (oid,h(source))!=(meta['blob'],meta['sha256']):raise RuntimeError(name)
  if sorted(v43.expected_modes(source))!=sorted(meta['modes']):raise RuntimeError((name,meta))
  mode=row['mode']; modes.setdefault(name,set()).add(mode)
  old=row['zig_observed']; ref=row['chromium_observed']
  assert not(old['error_name'] or old['assertion_failed'] or ref['error'] or ref['assertion_failed'])
  assert 0<old['assertions']==ref['assertions']
  includes=meta.get('includes', row.get('includes', []))
  helper=row.get('helper',False) or 'propertyHelper.js' in includes
  prefix=b'"use strict";\n' if mode=='strict' else b''
  if 'sm/non262-JSON-shell.js' in includes:
   assert h(shell_include)==d['include_sha256']
   prefix+=shell_include+b'\n'
  queue.append((name,mode,old,helper,prefix+source))
 assert all(modes[k]==set(d['admitted_details'][k]['modes']) for k in keys)
 proofs[filename]=h(p.read_bytes())
assert len(new)==375 and len(new|(old_full-excluded))==5384
bin=out/'candidate'
def probe(task):
 name,mode,old,helper,source=task
 try:
  r=subprocess.run([str(bin),'--phase-json']+(['--property-helper'] if helper else []),input=source,capture_output=True,timeout=4,check=True)
  if r.stderr:raise RuntimeError('stderr')
  actual=json.loads(r.stdout)
 except (subprocess.SubprocessError,ValueError,RuntimeError) as e:actual={'runner_error':str(e)}
 return {'path':name,'mode':mode,'expected':old,'observed':actual,'ok':actual==old}
with ThreadPoolExecutor(max_workers=4) as pool:rows=list(pool.map(probe,queue))
gaps=[r for r in rows if not r['ok']]
uri=read(out/'uri-pinned-replay.json')
assert not set(uri['new_both_mode_passes']) & (old_full|new)
r={'revision':PIN,'native_sha256':h(bin.read_bytes()),'baseline_progress_sha256':h(source_report.read_bytes()),
 'retained_additions':len(new)-len({g['path'] for g in gaps}),'required_additions':len(new),'mode_reruns':len(rows),
 'canonical_prior_total':len(new|(old_full-excluded)),'uri_overlap':[], 'archived_reports_sha256':proofs,
 'gaps':gaps,'rows':rows}
(out/'prior-v48-added.json').write_text(json.dumps(r,indent=2)+'\n')
print({k:v for k,v in r.items() if k not in ('rows','archived_reports_sha256')})
