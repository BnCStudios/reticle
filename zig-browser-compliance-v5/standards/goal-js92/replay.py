"""Measure unchanged pinned Test262 Symbol and symbol-keyed behavior."""
import collections
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
ROOT=Path(sys.argv[1]).resolve()
HERE=Path(__file__).resolve().parent
PIN="169bb1606b2fa39589677883e833eb5ebf210cd9"
REPO=ROOT / "wide-test262-source"
CHROME=next((ROOT/"chromium-reference-local/browsers").rglob("chrome-headless-shell-linux64/chrome-headless-shell"))
CHROME_SHA="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
sys.path.insert(0,str(ROOT/"zig-browser-compliance-v5/standards"))
from chromium_test262 import reference_tests
NATIVE={k:HERE/k/'test262' for k in ('baseline','candidate')}
def sha(b): return hashlib.sha256(b).hexdigest()
def git(*args): return subprocess.check_output(['git','-C',str(REPO),*args],env={**os.environ,'GIT_NO_LAZY_FETCH':'1'},timeout=6)
assert sha(CHROME.read_bytes())==CHROME_SHA
common={k:git('show',PIN+':harness/'+k) for k in ('sta.js','assert.js','propertyHelper.js','isConstructor.js','compareArray.js')}
harness_script='''
const output = input.map(item => {
  const frame = document.createElement("iframe");
  document.body.append(frame);
  const realm = frame.contentWindow;
  try {
    realm.eval(item.helpers);
    let calls = 0, insideArray = false;
    const original = realm.assert;
    realm.assert = Object.assign(function(...args) { calls++; return original(...args); }, original);
    for (const method of ["sameValue", "notSameValue", "throws", "compareArray"]) {
      realm.assert[method] = function(...args) {
        calls++;
        if (method !== 'compareArray') return original[method](...args);
        insideArray = true;
        try { return original[method](...args); } finally { insideArray = false; }
      };
    }
    const rawCompare = realm.compareArray;
    realm.compareArray = Object.assign(function (...args){ if (!insideArray) calls++; return rawCompare(...args); }, rawCompare);
    realm.eval(item.source);
    return {id:item.id, assertions:calls, error:null};
  } catch(error) {
    return {id:item.id, error:String(error.name)};
  } finally { frame.remove(); }
});
document.querySelector("pre").textContent = JSON.stringify(output);
'''
import chromium_test262 as cr
cr.SCRIPT=harness_script
families=('test/built-ins/Symbol','test/built-ins/Reflect','test/built-ins/Object','test/built-ins/JSON','test/built-ins/String','test/built-ins/Map','test/built-ins/Set','test/language/expressions/coalesce','test/language/expressions/logical-assignment')
population=git('ls-tree','-r','--name-only',PIN,*families).decode().splitlines()
safe=(HERE/'reviewed.txt').read_text().splitlines()
inventory=sorted(set(safe))
assert len(inventory)==len(safe) and all(x in population for x in inventory)
ledger_file=HERE/'prior.json.gz'
ledger=ledger_file.read_bytes()
assert sha(ledger)=='3433c9b500ed8443cad8ce286690f35bd2cd2cf59758bdadea1c32f87d2601f7'
import gzip
prior=json.loads(gzip.decompress(ledger))
assert prior['population']==53832 and prior['verified']==8402
assert not (set(inventory)&set(prior['verified_paths']))
rows=[];refs=[];rejected=[]
for path in inventory:
 raw=git('show',PIN+':'+path)
 source=raw.decode()
 meta, body=source.split('---*/',1)
 includes=re.search(r'(?m)^includes:\s*\[([^\]]*)\]\s*$',meta)
 helpers=includes[1].split(', ') if includes else []
 assert all(h in common and h not in ('sta.js','assert.js') for h in helpers),(path,helpers)
 is_negative=bool(re.search(r'(?m)^negative:',meta))
 if is_negative:
  assert re.search(r"(?m)^negative:\s*\n\s*phase: parse\s*\n\s*type: SyntaxError",meta),path
  assert '$DONOTEVALUATE();' in body
 flag=re.search(r'(?m)^flags:\s*\[([^\]]*)\]\s*$',meta)
 assert flag is None or flag[1] in ('onlyStrict','noStrict'),path
 clean=re.sub(r'(?m)//.*$','',body)
 clean=re.sub(r"\bnew\s+Function\s*\(\s*\)", "", clean)
 assert not re.search(r'\b(?:import|eval|Function|document|window|fetch|Worker|XMLHttpRequest)\s*\(',clean),path
 explicit=bool(re.search(r'\b(?:assert\s*\(|assert\.|compareArray\s*\(|verifyPrimordialCallableProperty\s*\(|verifyProperty\s*\()',clean))
 guard=bool(re.search(r'\bthrow\s+new\s+Test262Error\b',clean))
 assert explicit or guard or is_negative,path
 for mode in ('sloppy','strict') if not flag else (('strict',) if flag[1]=='onlyStrict' else ('sloppy',)):
  strict=b'"use strict";\n' if mode=='strict' else b''
  common_for= ['sta.js','assert.js',*helpers]
  native_for=[h for h in helpers if h not in ('propertyHelper.js','compareArray.js')]
  key=f'{path}::{mode}'
  refs.append(dict(id=key,source=(strict+raw).decode(),helpers=b'\n'.join(common[h] for h in common_for).decode()))
  native_payload=strict+b''.join(common[h]+b'\n' for h in native_for)+raw
  rows.append(dict(path=path,id=key,mode=mode,bytes_sha256=sha(raw),native_source_sha256=sha(native_payload),helpers=helpers,explicit=explicit,guard=guard,negative=is_negative,payload=native_payload))
def native(binary,row):
 try:
  cp=subprocess.run([str(binary),'--phase-json']+(['--property-helper'] if 'propertyHelper.js' in row['helpers'] else []),input=row['payload'],capture_output=True,check=True,timeout=5)
  if cp.stderr: raise ValueError('stderr')
  return json.loads(cp.stdout)
 except (subprocess.TimeoutExpired,subprocess.CalledProcessError,ValueError) as e:
  return dict(error_name='Runner:'+type(e).__name__,assertion_failed=False,assertions=0)

def work(row):
 for k,b in NATIVE.items():
  row[k]=native(b,row)

with ThreadPoolExecutor(max_workers=2) as pool:
 list(pool.map(work,rows))
ref=[]
with ThreadPoolExecutor(max_workers=2) as pool:
 for batch in pool.map(lambda group: reference_tests(CHROME, group), [refs[lo:lo+35] for lo in range(0,len(refs),35)]):
  ref.extend(batch)
assert len(ref)==len(refs)
for row, chrome in zip(rows,ref,strict=True):
 assert row['id']==chrome['id']
 row['reference']=chrome
 del row['payload']
 for lane in NATIVE:
  hit=row[lane]
  audited=False
  if not chrome['error']:
   if 'propertyHelper.js' in row['helpers']:
    # Native helper must execute all descriptor probes and agree with the stock helper's assertions.
    audited=chrome['assertions']==hit['assertions'] and hit['assertions']>0
   elif row['explicit']:
    audited=chrome['assertions']==hit['assertions'] and hit['assertions']>0
   else:
    audited=row['guard'] and hit['assertions']==chrome['assertions']==0
  row[lane+'_match']=(chrome['error']=='SyntaxError' and hit['error_name']=='InvalidSyntax' and hit['phase']=='parse' and not hit['assertion_failed'] and hit['assertions']==0) if row['negative'] else not (hit['error_name'] or hit['assertion_failed']) and audited

by_path=collections.defaultdict(list)
for row in rows: by_path[row['path']].append(row)
old=set(p for p, modes in by_path.items() if all(r['baseline_match'] for r in modes))
new=set(p for p, modes in by_path.items() if all(r['candidate_match'] for r in modes))
base_report={
 "revision":PIN,"prior_8402_ledger_sha256":sha(ledger),"chromium_sha256":CHROME_SHA,"binaries":{k:sha(p.read_bytes()) for k,p in NATIVE.items()},
 "harness_sha256":{k:sha(v) for k,v in common.items()},
 "family_population":len(population),"population":len(inventory),"mode_population":len(rows),
 "baseline_passes":sorted(old),"candidate_passes":sorted(new),"new_both_mode_passes":sorted(new-old),
 "lost_both_mode_passes":sorted(old-new),"results":rows,
 "candidate_outcomes":dict(collections.Counter(r['candidate']['error_name'] or ('match' if r['candidate_match'] else 'unmatched') for r in rows)),
 "chromium_outcomes":dict(collections.Counter(r['reference']['error'] or 'match' for r in rows)),
}
(HERE/'symbols-pinned-replay.json').write_text(json.dumps(base_report,indent=2)+'\n')
print(len(inventory),len(old),len(new),len(new-old),len(old-new),base_report['candidate_outcomes'],base_report['chromium_outcomes'])
