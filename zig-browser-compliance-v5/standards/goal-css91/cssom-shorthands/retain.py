from pathlib import Path
from importlib.util import spec_from_file_location,module_from_spec
from concurrent.futures import ThreadPoolExecutor
import argparse,json,hashlib
a=argparse.ArgumentParser()
for k in ('standards','ledger','native','baseline','output'):a.add_argument('--'+k,type=Path,required=True)
p=a.parse_args()
q=spec_from_file_location('s',p.standards/'goal-css47/cssom-exact.py');s=module_from_spec(q);q.loader.exec_module(s)
prior=json.loads(p.ledger.read_bytes());known=set(prior['verified_urls'])
base=json.loads(p.baseline.read_bytes()); rows=[r for r in base['results'] if r['id'] in known]
def replay(r):
 out=[s.native_query(p.native,(case['property'],case['value'])) for case in r['calls']]
 changes=[i for i,(prev,now) in enumerate(zip(r['native_observations'],out,strict=True)) if prev!=now]
 return dict(id=r['id'],assertions=len(out),changed=changes)
with ThreadPoolExecutor(max_workers=4) as pool: reports=list(pool.map(replay,rows))
summary=dict(prior_css_ledger_size=len(known),specified_originals_replayed=len(rows),observations=sum(len(r['calls']) for r in rows),changed=[r for r in reports if r['changed']],case_outcomes=reports)
p.output.write_text(json.dumps(summary,indent=2)+'\n')
print({k:v for k,v in summary.items() if k!='case_outcomes'});assert not summary['changed']
