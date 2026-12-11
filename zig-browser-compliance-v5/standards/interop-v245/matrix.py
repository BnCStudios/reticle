import argparse
from pathlib import Path
from hashlib import sha256,sha1
import collections,gzip,json,os,re,subprocess
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(); p.add_argument('--work',type=Path,required=True); p.add_argument('--prior-ledger',type=Path,required=True); p.add_argument('--corpus',type=Path,required=True); p.add_argument('--chromium',type=Path,required=True); a=p.parse_args()
d=a.work.resolve(strict=True)
ledger=a.prior_ledger.read_bytes(); data=json.loads(gzip.decompress(ledger)); pin=data['test262_source_commit']
baseline=d/'baseline-harness'; assert sha256(baseline.read_bytes()).hexdigest()==data['candidate_harness_sha256']
g=['git','-C',str(a.corpus)]; env={**os.environ,'GIT_NO_LAZY_FETCH':'1'}
def git(*xs):return subprocess.check_output([*g,*xs],env=env)
chromium=a.chromium.resolve(strict=True)
assert sha256(chromium.read_bytes()).hexdigest()=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
tree={}
for family in ('built-ins/Array/Symbol.species','built-ins/Array/of','built-ins/Array/from','built-ins/Object/subclass-object-arg.js','built-ins/Reflect/construct','built-ins/Map','built-ins/Set','built-ins/WeakMap','built-ins/WeakSet','language/statements/class/subclass-builtins','language/expressions/class/subclass-builtins','built-ins/Array/prototype','built-ins/Function/prototype/bind'):
 for x in git('ls-tree','-r',pin,'test/'+family).decode().splitlines():
  meta,path=x.split('\t')
  last=Path(path).name
  if family.endswith('/subclass-builtins') and last not in ('subclass-Array.js','subclass-Object.js','subclass-Map.js','subclass-Set.js','subclass-WeakMap.js','subclass-WeakSet.js'):continue
  if family in ('built-ins/Map','built-ins/Set','built-ins/WeakMap','built-ins/WeakSet') and not re.search(r'new.?target|subclass|proto-from-ctor-realm|constructor',last,re.I):continue
  if family=='built-ins/Array/prototype' and not re.search(r'species|subclass|(?:create-)?proto-from-ctor-realm',last,re.I):continue
  if family=='built-ins/Function/prototype/bind' and 'construct' not in last and '15.3.4.5.2-' not in last:continue
  tree[path]=meta.split()[-1]
rows=db=collections.defaultdict(list);fixtures={}
with sync_playwright() as w:
 browser=w.chromium.launch(executable_path=chromium,chromium_sandbox=True);version=browser.version
 ctx=browser.new_context(offline=True,service_workers='block')
 for path,oid in tree.items():
  if path in data['verified_paths']:continue
  raw=git('cat-file','blob',oid);assert sha1(f'blob {len(raw)}\0'.encode()+raw).hexdigest()==oid
  text=raw.decode();meta=text.split('/*---',1)[1].split('---*/',1)[0]
  field=lambda k:re.search(r'(?m)^'+k+r':\s*\[([^\]]*)\]',meta)
  includes=[] if not field('includes') else [x.strip() for x in field('includes')[1].split(',')]
  flags=[] if not field('flags') else [x.strip() for x in field('flags')[1].split(',')]
  expect=re.search(r'(?m)^negative:\s*\n\s*phase:\s*(\w+)\n\s*type:\s*(\w+)',meta)
  for strict in (False,) if 'noStrict' in flags or 'raw' in flags else (True,) if 'onlyStrict' in flags else (False,True):
   code=('"use strict";\n' if strict else '')+text
   q=ctx.new_page()
   for f in ('sta.js','assert.js',*includes):
    if f not in fixtures: fixtures[f]=git('show',f'{pin}:harness/{f}')
    q.add_script_tag(content=fixtures[f].decode())
   ref='not run: async or module' if 'async' in flags or 'module' in flags else q.evaluate("s=>{try{(0,eval)(s);return 'pass'}catch(e){return e?.name??'throw'}}",code);q.close()
   native={}
   for h in ('baseline-harness','test262'):
    a=subprocess.run([d/h,'--phase-json',*(['--property-helper'] if 'propertyHelper.js' in includes else [])],input=code.encode(),capture_output=True,timeout=20,check=True)
    assert not a.stderr
    native[h]=json.loads(a.stdout)
   hold=[]
   if 'async' in flags or 'module' in flags: hold.append('async/module fixture')
   if expect: hold.append('negative outside positive tranche')
   if set(includes)-{'propertyHelper.js'}:hold.append('unmodeled fixture: '+', '.join(set(includes)-{'propertyHelper.js'}))
   if ref!='pass':hold.append('incomplete Chromium')
   c=native['test262'];old=native['baseline-harness']
   new_pass=not hold and c['error_name'] is None and c['assertions']>0 and not c['assertion_failed']
   old_pass=old['error_name'] is None and old['assertions']>0 and not old['assertion_failed']
   db[path].append(dict(path=path,blob=oid,source_sha256=sha256(raw).hexdigest(),strict=strict,includes=includes,flags=flags,expected='pass' if not expect else list(expect.groups()),chromium=ref,native=native,old_pass=old_pass,new_pass=new_pass,hold=hold))
 browser.close()
new=[];previously=[]
for path,rr in db.items():
 if all(r['new_pass'] for r in rr):
  bucket=previously if all(r['old_pass'] for r in rr) else new
  bucket.append(path);print('existing' if bucket is previously else 'gain',path,flush=True)
 elif not all(r['hold'] for r in rr):
  print('native hold',path,[r['native']['test262'] for r in rr],flush=True)
record=dict(test262_source_commit=pin,previous_ledger_sha256=sha256(ledger).hexdigest(),candidate_harness_sha256=sha256((d/'test262').read_bytes()).hexdigest(),chromium_version=version,chromium_sha256=sha256(chromium.read_bytes()).hexdigest(),new_paths=sorted(new),newly_scored_preexisting_paths=sorted(previously),fixtures={f:sha256(b).hexdigest() for f,b in fixtures.items()},modes=[r for rr in db.values() for r in rr])
(d/'matrix.json').write_text(json.dumps(record,indent=2)+'\n');print('new true',len(new),'preexisting',len(previously),'modes all',len(record['modes']))
