"""Differential replay of every prior scored exact original through the same native CLI."""
import gzip,hashlib,json,os,re,subprocess,sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
H=Path(__file__).resolve().parent
repo=Path(sys.argv[1]).resolve()/'wide-test262-source'
b=(H/'prior.json.gz').read_bytes()
sha=lambda s:hashlib.sha256(s).hexdigest()
assert sha(b)=='33224118109b028c469ec29177dae6487f12d5016d558fdfb18917d0aa9eff0d'
prior=json.loads(gzip.decompress(b));pin=prior['revision']; paths=prior['verified_paths']
assert len(paths)==len(set(paths))==8354
g=['git','-C',str(repo)];env={**os.environ,'GIT_NO_LAZY_FETCH':'1'}
tree={}
for x in subprocess.check_output([*g,'ls-tree','-r','-z',pin,'test'],env=env).split(b'\x00'):
 if x:
  head,_,p=x.partition(b'\t');tree[p.decode()]=head.split()[-1]
assert all(p in tree for p in paths)
queue=[]
with subprocess.Popen([*g,'cat-file','--batch'],env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE) as q:
 for path in paths:
  oid=tree[path];q.stdin.write(oid+b'\n');q.stdin.flush()
  id,typ,n=q.stdout.readline().split()
  assert (id,typ)==(oid,b'blob')
  raw=q.stdout.read(int(n));assert q.stdout.read(1)==b'\n'
  assert hashlib.sha1(b'blob '+n+b'\x00'+raw).hexdigest().encode()==oid
  meta=raw.split(b'/*---',1)[1].split(b'---*/',1)[0]
  flags=re.search(rb'(?m)^flags:\s*\[([^\]]*)\]',meta)
  flags=flags[1] if flags else b''
  modes=('sloppy',) if b'noStrict' in flags or b'raw' in flags else ('strict',) if b'onlyStrict' in flags else ('sloppy','strict')
  for mode in modes:
   payload=(b'"use strict";\n' if mode=='strict' else b'')+raw
   queue.append((path,mode,sha(raw),payload,b'propertyHelper.js' in meta))
 q.stdin.close()
 assert q.wait()==0
def replay(row):
 path,mode,source_hash,payload,helper=row
 observed=[]
 for lane in ('baseline','candidate'):
  a=subprocess.run([H/lane/'test262','--phase-json',*(['--property-helper'] if helper else [])],input=payload,capture_output=True,timeout=6)
  assert a.returncode==0 and not a.stderr,(path,mode,a.returncode)
  observed.append(json.loads(a.stdout))
 return path,mode,source_hash,observed
changes=[]; counts=Counter(); output=[]
with ThreadPoolExecutor(max_workers=10) as pool:
 for path,mode,src,(old,new) in pool.map(replay,queue):
  counts['unchanged' if old==new else 'changed']+=1
  counts['old_error:'+str(old['error_name'])]+=1
  if old!=new:changes.append(dict(path=path,mode=mode,source_sha256=src,baseline=old,candidate=new))
  output.append([path,mode,src,sha(json.dumps(old,sort_keys=True).encode()),sha(json.dumps(new,sort_keys=True).encode())])
receipt=dict(population=len(paths),modes=len(queue),counts=counts,changes=changes,source_commit=pin,baseline_sha256=sha((H/'baseline/test262').read_bytes()),candidate_sha256=sha((H/'candidate/test262').read_bytes()),prior_sha256=sha(b),sealed_mode_rows_sha256=sha(json.dumps(output).encode()),scope='Exact source IDs and raw-mode diagnostic differential; not the full historical per-cohort scoring harness.')
(H/'retention.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(json.dumps(receipt,indent=2))
raise SystemExit(bool(changes))
