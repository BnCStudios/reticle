"""Confirm an admitted wide index never authorizes a huge traversal."""
from hashlib import sha256
from pathlib import Path
import argparse,json,subprocess
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--native',required=True)
parser.add_argument('--output',required=True)
args=parser.parse_args()
cases={
 'reversal_has_no_sparse_skip':'Array.prototype.reverse.call({length:9007199254740991});',
 'backward_miss_has_no_sparse_skip':'Array.prototype.lastIndexOf.call({length:9007199254740991},29);',
 'empty_separator_still_counts_reads':'Array.prototype.join.call({length:9007199254740991},"");',
}
results={}
for label,script in cases.items():
 source=script.encode()
 proc=subprocess.run([args.native,'--phase-json'],input=source,capture_output=True,timeout=10,check=True)
 result=json.loads(proc.stdout)
 assert result['error_name']=='WorkLimit' and result['phase']=='runtime' and not proc.stderr, (label,result)
 results[label]={'source_sha256':sha256(source).hexdigest(), 'native':result}
Path(args.output).write_text(json.dumps(results,indent=2)+'\n')
print('3/3 wide scans refused under the existing WorkLimit; no sparse skipping')
