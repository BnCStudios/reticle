"""Diagnostic discovery only. No credit without fresh dual-engine replay."""
import argparse,collections,concurrent.futures,gzip,hashlib,json,pathlib,re,subprocess,sys
import yaml
p=argparse.ArgumentParser(description=__doc__)
for n in ("standards","repo","ledger","native","output"):
 p.add_argument("--"+n,type=pathlib.Path,required=True)
a=p.parse_args()
sys.path.insert(0,str(a.standards.resolve()))
from wide_js import PIN,inventory,all_blobs,META
repo=a.repo.resolve(); binary=a.native.resolve()
ledger=a.ledger.read_bytes(); prior_doc=json.loads(ledger)
assert prior_doc["revision"]==PIN and prior_doc["verified"]==len(set(prior_doc["verified_paths"]))==6456
prior=set(prior_doc["verified_paths"])
def pick():
 population=[(n,b) for n,b in inventory(repo) if n not in prior and not n.endswith('_FIXTURE.js') and n.startswith(('test/built-ins/','test/language/','test/annexB/','test/staging/')) and not n.startswith('test/built-ins/Set/')]
 for n,b,raw in all_blobs(repo,population):
  try:
   if len(raw)>7800:continue
   m=META.search(raw.decode());z=yaml.safe_load(m[1]);flags=set(z.get('flags') or [])-{'generated'}
   if z.get('negative') or tuple(z.get('includes') or ()) not in ((),('compareArray.js',)) or flags not in (set(),{'noStrict'},{'onlyStrict'}):continue
   if any('Set.prototype' in f or f=='set-methods' for f in (z.get('features') or [])):continue
   src=m.string[m.end():]
   if not re.search(r"\bassert\s*[.(]", src):continue
   if z.get('includes') and not re.search(r"\bassert\s*\.\s*compareArray\s*\(",src):continue
   modes=['strict'] if flags=={'onlyStrict'} else ['non_strict'] if flags=={'noStrict'} else ['non_strict','strict']
   yield n,b,raw,modes,bool(z.get('includes'))
  except (yaml.YAMLError,AttributeError,UnicodeError,TypeError):continue
def run(x):
 n,b,raw,modes,compare=x; out=[]
 for m in modes:
  try:
   r=subprocess.run([binary,'--phase-json'],input=(b'"use strict";\n' if m=='strict' else b'')+raw,capture_output=True,timeout=.75)
   v=json.loads(r.stdout)
   if r.returncode or r.stderr or v['error_name'] or v['phase'] or v['assertion_failed'] or not v['assertions']:return None
   out.append(v['assertions'])
  except (subprocess.SubprocessError,ValueError,KeyError):return None
 return dict(path=n,blob=b,modes=modes,includes=['compareArray.js'] if compare else [],native_assertions=out)
rows=list(pick());print('scanning',len(rows),flush=True)
with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
 accepted=[r for r in pool.map(run,rows) if r]
sha=lambda raw:hashlib.sha256(raw).hexdigest()
doc=dict(revision=PIN,prior_ledger_sha256=sha(ledger),native_sha256=sha(binary.read_bytes()),tested=len(rows),native_only=len(accepted),results=accepted)
a.output.write_bytes(gzip.compress((json.dumps(doc,indent=2,sort_keys=True)+"\n").encode(),mtime=0))
print('native only',len(accepted),collections.Counter('compareArray.js' if x['includes'] else 'standard' for x in accepted),flush=True)
print(collections.Counter('/'.join(d['path'].split('/')[:4]) for d in accepted).most_common(30),flush=True)
