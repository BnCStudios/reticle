"""Verify byte-for-byte legacy HTML tree oracle behavior for the 62 pinned .dat files."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import re
import subprocess
from verify_wpt import REV, git_blob, sha

def replay(args):
 manifest=json.loads(Path(__file__).with_name('html-tree-blobs.json').read_bytes())
 cases=[]
 for name, expected in sorted(manifest.items()):
  source=(args.wpt/'html/syntax/parsing/resources'/name).read_bytes()
  assert git_blob(source)==expected
  for order,row in enumerate(re.split(rb'(?m)^#data\r?\n',source)[1:],1):
   chunks=re.split(rb'(?m)^#(?:errors|new-errors|script-on|script-off|document-fragment|document)\s*$',row,maxsplit=1)
   body=chunks[0]
   assert not body or body.endswith(b'\n')
   commands=[['snapshot'],['snapshot-dom'],['snapshot-strict'],['snapshot-parse-scripting-enabled'],['snapshot-parse-inert']]
   frag=re.search(rb'(?m)^#document-fragment\n([^\n]+)\n',row)
   if frag:
    t=frag[1].decode().split()
    context=t if len(t)==2 else ['html',*t]
    commands.extend([['snapshot-fragment',*context],['snapshot-fragment-template-contents',*context]])
   cases.append((name+f':{order:04d}',body[:-1],commands))
 def invoke(binary,cmd,body):
  r=subprocess.run([binary,*cmd],input=body,capture_output=True,timeout=10)
  return [r.returncode,sha(r.stdout),sha(r.stderr)]
 def compare(case):
  name,body,commands=case
  evidence=[]
  for cmd in commands:
   prior=invoke(args.baseline,cmd,body)
   now=invoke(args.native,cmd,body)
   assert prior==now,(name,cmd)
   evidence.append([cmd,*prior])
  return [name,evidence]
 assert len(manifest)==62 and len(cases)==1973
 with ThreadPoolExecutor(10) as p:results=list(p.map(compare,cases))
 count=sum(len(evidence) for _,evidence in results)
 assert count==10277
 proof={'wpt_revision':REV,'files':len(manifest),'originals':len(cases),'invocations':count,
        'verified_same_prior_current':True,'evidence_sha256':sha(json.dumps(results,sort_keys=True).encode())}
 args.out.write_text(json.dumps(proof,sort_keys=True,indent=2)+'\n')
 print(proof)

if __name__=='__main__':
 p=argparse.ArgumentParser()
 for arg in ('wpt','baseline','native','out'):p.add_argument('--'+arg,type=Path,required=True)
 replay(p.parse_args())
