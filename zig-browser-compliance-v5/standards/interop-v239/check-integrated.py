import argparse, gzip, hashlib, json, os, subprocess
from pathlib import Path
p=argparse.ArgumentParser()
for k in ('repo','proof','binary','source','out'): p.add_argument('--'+k,type=Path,required=True)
a=p.parse_args()
def sha(b):return hashlib.sha256(b).hexdigest()
bind=json.loads((a.proof/'matrix.json').read_bytes())
adj=json.loads((a.proof/'adjacent-reference.json').read_bytes())
ledger=json.load(gzip.open(a.proof/'release-js-real-bind.json.gz'))
pin=ledger['test262_source_commit']
assert len(ledger['new_paths'])==len(set(ledger['new_paths']))==85
old_context={**os.environ,'GIT_NO_LAZY_FETCH':'1'}
g=['git','-C',str(a.repo)]
results=[]
for source,key,sha_key in [(bind,'candidate','sha256'),(adj,'test262','source_sha256')]:
    # The final sealed ledger includes seven restricted accessor cases
    # beyond the original scout's provisional candidate path list.
    accept=set(ledger['new_paths'])
    assert source['test262_source_commit']==pin
    for row in source['modes']:
        if row['path'] not in accept: continue
        blob=subprocess.check_output([*g,'rev-parse',f'{pin}:{row["path"]}'],env=old_context).decode().strip()
        assert blob==row['blob']
        raw=subprocess.check_output([*g,'cat-file','blob',blob],env=old_context)
        assert sha(raw)==row[sha_key] and row['chromium']=='pass'
        script=(b'"use strict";\n' if row['strict'] else b'')+raw
        cli=[str(a.binary.resolve()),'--phase-json',*(['--property-helper'] if 'propertyHelper.js' in row['includes'] else [])]
        actual=subprocess.run(cli,input=script,capture_output=True,check=True,timeout=30)
        got=json.loads(actual.stdout)
        assert not actual.stderr and got==row[key],(row['path'],row['strict'],got,row[key])
        assert got['error_name'] is None and got['assertions'] and not got['assertion_failed']
        results.append({'path':row['path'],'strict':row['strict'],'blob':blob,'source_sha256':sha(raw),'assertions':got['assertions']})
assert len(results)==len({(r['path'],r['strict']) for r in results})==170
assert {r['path'] for r in results}==set(ledger['new_paths'])
a.out.write_text(json.dumps({'scope':'Integrated VM plus independent parser-writer View helper, exact re-execution of all credited new modes','source_sha256':sha(a.source.read_bytes()),'binary_sha256':sha(a.binary.read_bytes()),'test262_source_commit':pin,'files':85,'modes':len(results),'results':results},indent=2)+'\n')
print('170 exact integrated native modes match the sealed oracle-backed baseline')
