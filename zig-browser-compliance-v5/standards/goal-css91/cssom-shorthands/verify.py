"""Replays complete original CSSOM harness fixtures against native and pinned Chrome."""
from pathlib import Path
from importlib.util import spec_from_file_location,module_from_spec
from concurrent.futures import ThreadPoolExecutor
import argparse,json,hashlib,gzip,collections,re
p=argparse.ArgumentParser(description=__doc__)
for n in ('standards','native','chromium','ledger','output'):p.add_argument('--'+n,type=Path,required=True)
p.add_argument('--select',default='.*');p.add_argument('--stock-incomplete',action='store_true')
p.add_argument('--baseline',type=Path);p.add_argument('--source-precomputed',type=Path)
a=p.parse_args()
s0=spec_from_file_location('shared',a.standards/'goal-css47/cssom-exact.py');s=module_from_spec(s0);s0.loader.exec_module(s)
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert sha(a.chromium)==s.CHROME
ledger=json.loads(a.ledger.read_bytes());old=set(ledger['verified_urls'])
assert ledger['revision']==s.REVISION and ledger['denominator']==40514 and ledger['verified']==len(old)
rows=s.enrollment()[0]
rows=[r for r in rows if r['id'] not in old and re.search(a.select,r['id'])]
def native_row(r,native):
    obs=[s.native_query(native,(c['property'],c['value'])) for c in r['calls']]
    states=[s.assess(c,x) for c,x in zip(r['calls'],obs,strict=True)]
    return dict(observed=obs,states=states,complete=all(x=='pass' for x in states))
cached={}
if a.source_precomputed:
 pre=json.loads(a.source_precomputed.read_bytes())
 assert pre['revision']==s.REVISION and pre['native_sha256']==sha(a.native)
 cached={r['id']:dict(observed=r['native_observations'],states=r['native_case_status'],complete=r['native_complete']) for r in pre['results']}
def scan(r):
 if cached:native=cached[r['id']]
 else:native=native_row(r,a.native)
 return dict(r,native=native,baseline=native_row(r,a.baseline) if a.baseline else None)
with ThreadPoolExecutor(max_workers=4) as pool:
 rows=list(pool.map(scan,rows))
candidates=[r for r in rows if a.stock_incomplete or r['native']['complete']]
print('native complete',sum(r['native']['complete'] for r in rows),'/',len(rows),'candidate stock',len(candidates),flush=True)
ctl=s.authored()
stock=s.chromium_run(a.chromium.resolve(),candidates,ctl)
for row in ctl:
    out=stock.pop(row['id'])
    assert out['complete_names'] and out['all_requests_expected'] and out['harness_status']==0
    assert row['pass_expected']==(out['status']=='match')==native_row(row,a.native)['complete']
for r in rows:r['chromium']=stock.get(r['id'],{'status':'not_run_native_incomplete'})
verified=sorted(r['id'] for r in rows if r['native']['complete'] and r['chromium']['status']=='match')
result=dict(revision=s.REVISION,denominator=40514,inventory_sha256=sha(s.INV),prior_ledger_sha256=sha(a.ledger),native_sha256=sha(a.native),baseline_sha256=sha(a.baseline) if a.baseline else None,chromium_sha256=s.CHROME,verified_ids=verified,helper_hashes={x:hashlib.sha256(b).hexdigest() for x,b in s.helpers().items()},results=rows)
payload=(json.dumps(result,indent=2,sort_keys=True,ensure_ascii=False)+'\n').encode()
a.output.write_bytes(gzip.compress(payload,mtime=0) if a.output.suffix=='.gz' else payload)
print('verified',len(verified),'stock',collections.Counter(r['chromium']['status'] for r in rows),flush=True)
print(*verified,sep='\n')
