"""Replay precisely the published v62 URI and closed Test262 increments."""
import gzip,hashlib,json,os,subprocess,sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from collections import defaultdict
work,base,out=map(Path,sys.argv[1:4])
stage=base/'zig-browser-compliance-v5/standards'
archive=stage/'goal-js62'
repo=work/'wide-test262-source'
sys.path.insert(0,str(stage))
from wide_js import all_blobs,inventory,PIN
sha=lambda b:hashlib.sha256(b).hexdigest()
read=lambda p:json.loads(gzip.decompress(p.read_bytes()) if p.suffix=='.gz' else p.read_bytes())
git=lambda *cmd:subprocess.check_output(['git','-C',str(repo),*cmd],env={**os.environ,'GIT_NO_LAZY_FETCH':'1'},timeout=30)
ledger=read(archive/'release-js-progress.json')
assert ledger['verified']==6456 and ledger['population']==53832 and ledger['revision']==PIN
uri=read(archive/'uri-pinned-replay.json.gz')
closed=read(archive/'replay-uri-closed-final.json.gz')
assert ledger['proof_sha256']['uri-pinned-replay.json.gz']==sha((archive/'uri-pinned-replay.json.gz').read_bytes())
assert ledger['proof_sha256']['replay-uri-closed-final.json.gz']==sha((archive/'replay-uri-closed-final.json.gz').read_bytes())
old=read(archive/'prior-ids.json.gz');a=set(uri['new_both_mode_passes']);b=set(closed['verified_ids'])
assert len(a)==99 and len(b)==973 and len(old)==5384 and not a&b and not (a|b)&set(old)
assert set(ledger['verified_paths'])==a|b|set(old)
for report_sha in (uri['binaries']['candidate'],closed['native_sha256']):
 assert report_sha==ledger['native_test_harness_sha256']
paths=dict(inventory(repo))
source={p:(blob,raw) for p,blob,raw in all_blobs(repo,[(p,paths[p]) for p in sorted(a|b)])}
helper={}
for name in {'decimalToHexString.js','isConstructor.js'}:
 raw=git('show',PIN+':harness/'+name)
 assert sha(raw)==uri['harness_sha256'][name]
 helper[name]=raw
queue=[]
for row in uri['results']:
 path=row['path']
 if path not in a:continue
 assert row['candidate_match']
 raw=source[path][1]
 assert sha(raw)==row['bytes_sha256']
 strict=b'"use strict";\n' if row['mode']=='strict' else b''
 prefix=b''.join(helper[x]+b'\n' for x in row['helpers'] if x!='propertyHelper.js')
 payload=strict+prefix+raw
 assert sha(payload)==row['native_source_sha256']
 queue.append(('uri',path,row['mode'],payload,'propertyHelper.js' in row['helpers'],row['candidate']))
for row in closed['results']:
 path=row['path']
 assert path in b and row['includes']==[]
 meta=closed['admitted_details'][path]
 blob,raw=source[path]
 assert (blob,sha(raw))==(meta['blob'],meta['sha256'])
 strict=b'"use strict";\n' if row['mode']=='strict' else b''
 queue.append(('closed',path,row['mode'],strict+raw,False,row['zig_observed']))
assert len(queue)==2144 and len({(r[1],r[2]) for r in queue})==2144
states=defaultdict(set)
for kind,path,mode,*_ in queue:
 states[path].add(mode)
assert all(m==({'strict','sloppy'} if p in a else {'strict','non_strict'}) for p,m in states.items())
native=out/'candidate'
def run(row):
 kind,path,mode,payload,prop,expected=row
 try:
  q=subprocess.run([native,'--phase-json']+(['--property-helper'] if prop else []),input=payload,capture_output=True,timeout=4,check=True)
  if q.stderr:raise RuntimeError('stderr')
  got=json.loads(q.stdout)
 except (RuntimeError,ValueError,subprocess.SubprocessError) as e:got={'runner_error':str(e)}
 return dict(path=path,mode=mode,cohort=kind,expected=expected,native=got,ok=got==expected)
with ThreadPoolExecutor(max_workers=4) as pool:rows=list(pool.map(run,queue))
bad=[r for r in rows if not r['ok']]
outcome=dict(pin=PIN,native_sha256=sha(native.read_bytes()),historical_ledger_sha256=sha((archive/'release-js-progress.json').read_bytes()),
  retained_uri=len(a-{r['path'] for r in bad}),retained_closed=len(b-{r['path'] for r in bad}),
  modes=len(rows),lost=sorted({r['path'] for r in bad}),gaps=bad,observations=rows)
(out/'prior-v62-cohorts.json.gz').write_bytes(gzip.compress((json.dumps(outcome,indent=2)+'\n').encode(),mtime=0))
print({k:v for k,v in outcome.items() if k!='observations'})
raise SystemExit(bool(bad))
