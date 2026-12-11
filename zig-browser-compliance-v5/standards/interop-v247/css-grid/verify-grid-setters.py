"""Replay original observed WPT shorthand calls through native declaration state."""
from pathlib import Path
import argparse,hashlib,json,subprocess
p=argparse.ArgumentParser();p.add_argument('oracle',type=Path);p.add_argument('probe',type=Path);p.add_argument('ledger',type=Path);p.add_argument('wpt',type=Path);a=p.parse_args()
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert sha(a.oracle)=='7aa82243fafa39f2e06dc812c03593a9cf0c5b515ec1c5a79c45eebb24191df5'
src=json.loads(a.oracle.read_bytes()); ledger=set(json.loads(a.ledger.read_bytes())['verified_urls'])
res={}
for fixture in ['grid-template-shorthand','grid-shorthand']:
 url='/css/css-grid/parsing/'+fixture+'.html'
 assert url not in ledger
 saved=src['fixtures'][url]
 assert saved['whole_reference_pass'] and sha(a.wpt/url[1:])==saved['source_sha256']
 for p,h in saved['requests']: assert sha(a.wpt/p[1:])==h
 checks=iter(saved['reference']['results']); cases=[]
 for obs in saved['observed']:
  assert obs['kind']=='shorthand'
  prop,value,longhands=obs['args'][:3]
  names=sorted(longhands)
  req=dict(property=prop,raw=value,longhands=names)
  out=json.loads(subprocess.run([str(a.probe.resolve())],input=json.dumps(req).encode(),check=True,capture_output=True,timeout=15).stdout)
  results=[]
  for n,name in enumerate(names):
   x=next(checks);assert x['name'].endswith('should set '+name)
   match=x['status']==0 and out['values'][n]==longhands[name]==out['roundtrips'][n]
   results.append(dict(reference=x,name=name,match=match))
  x=next(checks);assert x['name'].endswith('should not set unrelated longhands')
  match=x['status']==0 and out['accepted'] and out['before_count']==out['after_count']==0 and out['set_count']==len(names) and out['before_text']==out['after_text']==''
  results.append(dict(reference=x,name='only owned slots',match=match))
  cases.append(dict(request=req,oracle=longhands,native=out,results=results))
 assert next(checks,None) is None
 res[url]=dict(source_sha256=saved['source_sha256'],served=saved['requests'],cases=cases,whole_pass=all(x['match'] for c in cases for x in c['results']))
print(json.dumps(dict(native_sha256=sha(a.probe),fixtures=res),indent=2))
assert sum(len(c['results']) for f in res.values() for c in f['cases'])==91
assert all(y['whole_pass'] for y in res.values())
