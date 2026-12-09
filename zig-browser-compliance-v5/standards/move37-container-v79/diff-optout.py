#!/usr/bin/env python3
"""Opt-out differential on stock WPT bytes from the prior 1,668 render ledger.
Not the original scored reftest profiles and not a parity score.
"""
import argparse, concurrent.futures, gzip, hashlib, json, subprocess
from collections import Counter
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--ledger',type=Path,required=True)
p.add_argument('--wpt',type=Path,required=True)
p.add_argument('--baseline',type=Path,required=True)
p.add_argument('--candidate',type=Path)
p.add_argument('--expected',type=Path)
p.add_argument('--output',type=Path,required=True)
p.add_argument('--jobs',type=int,default=8)
a=p.parse_args()
digest=lambda x:hashlib.sha256(x).hexdigest()
ledger=json.loads(gzip.decompress(a.ledger.read_bytes()))
assert ledger['revision']=='87fa1c988337be8a0629c8f78d7a89c8d29d8c32' and ledger['population']==ledger['retained']==1668
pairs={}
for row in ledger['results']:
 assert row['retained']
 for att in row['attempts']:
  for path,sha in ((row['url'][1:],att['test_git_blob']),(att['reference'],att['reference_git_blob'])):
   assert not path.startswith('/') and '..' not in Path(path).parts
   assert pairs.setdefault(path,sha)==sha
ref={str(k):v for k,v in sorted(pairs.items())}
fonts=Path('/usr/share/fonts/truetype/noto')
opts=['--font-regular',str(fonts/'NotoSans-Regular.ttf'),'--font-bold',str(fonts/'NotoSans-Bold.ttf')]
opts=opts if all(Path(opts[i]).is_file() for i in (1,3)) else []
mode=['--certify-static','--standards-body-flow','--viewport','800','600',*opts]
def run(exe, name, content):
 parser=['--static-xhtml'] if name.endswith(('.xhtml','.xht')) else ['--recover-static-html']
 proc=subprocess.run([str(exe.resolve()),'snapshot',*mode,*parser],input=content,capture_output=True,timeout=15)
 return [proc.returncode,len(proc.stdout),digest(proc.stdout),digest(proc.stderr)]
def one(entry):
 name,expected=entry
 body=(a.wpt/name).read_bytes()
 got=hashlib.sha1(b'blob '+str(len(body)).encode()+b'\0'+body).hexdigest()
 assert expected==got,(name,got)
 base=record[name] if record is not None else run(a.baseline,name,body)
 cand=run(a.candidate,name,body) if a.candidate else None
 return name,base,cand
record=None
if a.expected:
 data=json.loads(a.expected.read_text())
 assert data['ledger_sha256']==digest(a.ledger.read_bytes())
 assert data['baseline_sha256']==digest(a.baseline.read_bytes())
 assert data['flags']==mode and set(data['results'])==set(ref)
 record=data['results']
with concurrent.futures.ThreadPoolExecutor(a.jobs) as t:
 rows=list(t.map(one,ref.items()))
changes=[{'path':n,'baseline':x,'candidate':y} for n,x,y in rows if y is not None and x!=y]
out={'ledger_sha256':digest(a.ledger.read_bytes()),'baseline_sha256':digest(a.baseline.read_bytes()),'candidate_sha256':digest(a.candidate.read_bytes()) if a.candidate else None,'flags':mode,'results':{n:x for n,x,_ in rows},'files':len(rows),'baseline_exit_codes':dict(Counter(x[0] for _,x,_ in rows)),'changes':changes}
a.output.write_text(json.dumps(out,sort_keys=True,separators=(',',':'))+'\n')
print({k:out[k] for k in ('files','baseline_exit_codes')},'changed',len(changes))
raise SystemExit(bool(changes))
