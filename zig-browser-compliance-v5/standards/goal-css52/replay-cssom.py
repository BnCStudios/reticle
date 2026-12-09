"""Compare complete pinned CSSOM fixture modes; retain prior native scope."""
import argparse, collections, hashlib, importlib.util, json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
ROOT=next(p for p in Path(__file__).resolve().parents if (p/"zig-browser-compliance-v5").is_dir())
S=ROOT/'zig-browser-compliance-v5/standards'
def load(path):
 spec=importlib.util.spec_from_file_location(path.stem,path)
 module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module);return module
base=load(S/'goal-css47/computed-exact.py')
specmod=load(S/'goal-css47/cssom-exact.py')
extra=load(S/'goal-css49/exact-extra.py')
TARGETS=set('column-count column-width column-height columns column-fill column-wrap column-span column-rule-width column-rule-style contain-intrinsic-size contain-intrinsic-width contain-intrinsic-height contain-intrinsic-inline-size contain-intrinsic-block-size contain grid-auto-flow grid-gap grid-row-gap grid-column-gap orphans widows flex-line-count reading-order page shape-image-threshold shape-margin'.split())
def prep(kind):
 d51=json.loads((S/'goal-css51/release-css-progress.json').read_bytes())
 previous=set(d51['verified_urls'])
 assert len(previous)==d51['verified']==628
 if kind=='specified':
  rows=json.loads((S/'goal-css48/release-specified.json').read_bytes())['results']
  return rows,previous
 rows={}
 for p in (S/'goal-css48/release-computed.json',S/'goal-css49/computed-isolated.json',S/'goal-css49/computed-state-inclusive.json'):
  for row in json.loads(p.read_bytes())['results']:
   rows[row['id']]=row
 for r in base.prepare(False,True)[0]:
  rows.setdefault(r['id'],r)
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
 p.add_argument('--chromium',type=Path);p.add_argument('--retain',action='store_true')
 a=p.parse_args(); exe=a.native.resolve(); original_native_sha=hashlib.sha256(exe.read_bytes()).hexdigest()
 rows,previous=prep(a.kind)
 if a.retain:
  selected=[r for r in rows if r['id'] in previous and r.get('native_complete') and r.get('chromium',r.get('fresh_chromium',{})).get('status')=='match']
 else:
  selected=[r for r in rows if r['id'] not in previous and {x['property'] for x in r['calls']}<=TARGETS]
 with ThreadPoolExecutor(max_workers=4) as workers:
  scored=list(workers.map(lambda r:query_row(a.kind,exe,r),selected))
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
 report={'native_sha256':original_native_sha,'wpt_revision':specmod.REVISION,'population':40514,'kind':a.kind,'admitted':len(scored),'verified_ids':wins,'retained_old_ids':retained,'lost_prior_ids':losses,'fresh_chromium_sha256':specmod.CHROME if a.chromium else None,'results':scored}
 a.output.write_text(json.dumps(report,indent=2,ensure_ascii=False)+'\n')
 print('fresh pairs',len(wins),'prior native retained',len(retained),'prior native losses',len(losses))
if __name__=='__main__':main()
