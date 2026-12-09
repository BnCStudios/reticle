"""Compare complete pinned CSSOM fixture modes; retain prior native scope."""
import argparse, collections, hashlib, importlib.util, json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
ROOT=next(p for p in Path(__file__).resolve().parents if (p/'zig-browser-compliance-v5/standards/goal-css52/release-css-progress.json').is_file())
S=ROOT/'zig-browser-compliance-v5/standards'
def load(path):
 spec=importlib.util.spec_from_file_location(path.stem,path)
 module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module);return module
base=load(S/'goal-css47/computed-exact.py')
specmod=load(S/'goal-css47/cssom-exact.py')
extra=load(S/'goal-css49/exact-extra.py')
TARGETS=set("""background-position background-position-x background-position-y mask-position object-position perspective-origin transform-origin background-clip background-origin background-size background-repeat mask-size mask-repeat mask-origin mask-clip
width height min-width min-height max-width max-height inline-size block-size max-inline-size max-block-size min-inline-size min-block-size
size min-size max-size aspect-ratio text-decoration-line text-decoration-style text-underline-position text-decoration-thickness text-underline-offset
text-emphasis-position text-decoration-skip-ink text-decoration-skip-spaces text-decoration-inset translate rotate scale perspective transform-box
box-shadow text-shadow column-rule outline baseline-source alignment-baseline dominant-baseline baseline-shift text-box-trim color-interpolation-filters font-family font-language-override font-palette font-variation-settings font-feature-settings""".split())
for root in ("inset","margin","padding","scroll-margin","scroll-padding"):
 TARGETS.update(root+part for part in ("-block","-inline","-block-start","-block-end","-inline-start","-inline-end"))
for root in ("border-block","border-inline"):
 TARGETS.update(root+side+kind for side in ("","-start","-end") for kind in ("","-color","-style","-width"))

def prep(kind):
 d51=json.loads((S/'goal-css52/release-css-progress.json').read_bytes())
 previous=set(d51['verified_urls'])
 assert len(previous)==d51['verified']==671
 if kind=='specified':
  rows={}
  for f in (S/'goal-css48/release-specified.json',S/'goal-css52/paired-specified.json'):
   snapshot=json.loads(f.read_bytes())
   passes=set(snapshot['verified_ids'])
   for row in snapshot['results']:
    if row['id'] in passes:row={**row,'prior_credited':True}
    if row['id'] not in rows or row.get('prior_credited'):rows[row['id']]=row
  return list(rows.values()),previous
 rows={}
 for p in (S/'goal-css48/release-computed.json',S/'goal-css49/computed-isolated.json',S/'goal-css49/computed-state-inclusive.json',S/'goal-css52/paired-computed.json'):
  snapshot=json.loads(p.read_bytes()); passes=set(snapshot['verified_ids'])
  for row in snapshot['results']:
   if row['id'] in passes:row={**row,'prior_credited':True}
   if row['id'] not in rows or row.get('prior_credited'):rows[row['id']]=row
 for r in base.prepare(False,True)[0]:
  rows.setdefault(r['id'],r)
 # The old opportunity classifier excluded the entire transform namespace
 # as geometry. These selected longhands are computed without an invented
 # layout box; revalidate the whole fixture and closed authored font setup.
 census=json.loads(base.ROSTER.read_bytes())
 for row in census['results']:
  if row['id'] in rows or not set(row.get('properties',[])) <= {'translate','rotate','scale','transform-box','background-size','mask-size'}:
   continue
  raw=verified(row)
  tier,checked=base.m.classify(raw)
  assert tier==row['tier'] and all(row[k]==v for k,v in checked.items())
  try:
   setup,_=base.m.static_context(base.m.Fixture(raw).setup)
  except base.m.Refusal:
   continue
  if any(x['property']!='font-size' for x in setup):
   continue
  rows[row['id']]={**row,'context':base.case_context({**row,'setup':setup})}
 return list(rows.values()),previous
def verified(row):
 raw=specmod.verified_bytes(specmod.SOURCE/row['path'],('100644',row['blob']))
 if hashlib.sha256(raw).hexdigest()!=row['sha256']:raise ValueError('fixture changed: '+row['id'])
 return raw
def query_row(kind,exe,row):
 verified(row)
 if kind=='specified':
  calls=[specmod.native_query(exe,(c['property'],c['value'])) for c in row['calls']]
  status=[specmod.assess(c,o) for c,o in zip(row['calls'],calls,strict=True)]
  return {**row,'live_native':calls,'live_status':status,'live_complete':all(s=='pass' for s in status)}
 if 'context' not in row:
  row={**row,'context':base.case_context(row)}
 if len(row['properties'])>1:
  observed=extra.with_actual_state(exe,row)
  second=extra.with_actual_state(exe,row,'specified')
  return {**observed,'live_status':observed['native_case_status'],'live_complete':observed['native_complete'] and second['native_complete']}
 native=[base.native_observation(exe,c['property'],c['specified'],json.dumps(row['context'],sort_keys=True,ensure_ascii=False,separators=(',',':')).encode()) for c in row['calls']]
 statuses=[base.assess(c,n) for c,n in zip(row['calls'],native,strict=True)]
 return {**row,'live_native':native,'live_status':statuses,'live_complete':all(s=='pass' for s in statuses)}

def main():
 p=argparse.ArgumentParser(); p.add_argument('--kind',choices=('specified','computed'),required=True)
 p.add_argument('--native',type=Path,required=True); p.add_argument('--output',type=Path,required=True)
 p.add_argument('--chromium',type=Path);p.add_argument('--baseline',type=Path);p.add_argument('--retain',action='store_true')
 a=p.parse_args(); exe=a.native.resolve(); original_native_sha=hashlib.sha256(exe.read_bytes()).hexdigest()
 rows,previous=prep(a.kind)
 if a.retain:
  selected=[r for r in rows if r['id'] in previous and r.get('prior_credited')]
 else:
  selected=[r for r in rows if r['id'] not in previous and {x['property'] for x in r['calls']}<=TARGETS]
 with ThreadPoolExecutor(max_workers=4) as workers:
  scored=list(workers.map(lambda r:query_row(a.kind,exe,r),selected))
 if a.baseline:
  prior_sha=hashlib.sha256(a.baseline.read_bytes()).hexdigest()
  with ThreadPoolExecutor(max_workers=4) as workers:
   prior=list(workers.map(lambda r:query_row(a.kind,a.baseline.resolve(),r),selected))
  assert hashlib.sha256(a.baseline.read_bytes()).hexdigest()==prior_sha
  for new,old in zip(scored,prior,strict=True):new['v52_native_complete']=old['live_complete']
 else:prior_sha=None
 candidates=[r for r in scored if r['live_complete']]
 print(a.kind,'native complete',len(candidates),'/',len(scored),flush=True)
 if a.chromium:
  chrome=a.chromium.resolve()
  assert hashlib.sha256(chrome.read_bytes()).hexdigest()==specmod.CHROME
  if a.kind=='specified':
   witness=specmod.chromium_run(chrome,candidates,specmod.authored())
  else:
   base.s.HELPERS=base.m.HELPERS; base.s.expected_name=base.name
   witness=base.s.chromium_run(chrome,candidates,base.controls())
  for ctrl in (specmod.authored() if a.kind=='specified' else base.controls()):
   wanted=ctrl.get('pass_expected',ctrl.get('should_match'))
   ref=witness[ctrl['id']]
   assert (ref['status']=='match')==wanted and ref['all_requests_expected'] and ref['complete_names'] and ref['harness_status']==0
   if a.kind=='specified':
    passed=all(specmod.assess(c,specmod.native_query(exe,(c['property'],c['value'])))=='pass' for c in ctrl['calls'])
   else:
    ctx=json.dumps(ctrl['context'],sort_keys=True,ensure_ascii=False,separators=(',',':')).encode()
    passed=all(base.assess(c,base.native_observation(exe,c['property'],c['specified'],ctx))=='pass' for c in ctrl['calls'])
   assert passed==wanted,(ctrl['id'],passed,wanted)
 else:witness={}
 for r in scored:
  r['fresh_chromium']=witness.get(r['id'],{'status':'not_run'})
 wins=[r['id'] for r in scored if r['live_complete'] and r['fresh_chromium']['status']=='match']
 retained=[r['id'] for r in candidates] if a.retain else []
 losses=[r['id'] for r in scored if not r['live_complete']] if a.retain else []
 assert hashlib.sha256(exe.read_bytes()).hexdigest()==original_native_sha
 report={'native_sha256':original_native_sha,'wpt_revision':specmod.REVISION,'population':40514,'kind':a.kind,'admitted':len(scored),'verified_ids':wins,'actual_v52_native_sha256':prior_sha,'verified_native_behavior_gains':[r['id'] for r in scored if r['id'] in wins and r.get('v52_native_complete') is False],'retained_old_ids':retained,'lost_prior_ids':losses,'fresh_chromium_sha256':specmod.CHROME if a.chromium else None,'results':scored}
 a.output.write_text(json.dumps(report,indent=2,ensure_ascii=False)+'\n')
 print('fresh pairs',len(wins),'prior native retained',len(retained),'prior native losses',len(losses))
if __name__=='__main__':main()
