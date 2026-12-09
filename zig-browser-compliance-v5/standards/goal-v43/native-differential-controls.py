import argparse
import hashlib
import sys, pathlib, subprocess,json
parser=argparse.ArgumentParser()
parser.add_argument("--harness", required=True,type=pathlib.Path)
parser.add_argument("--chromium", required=True,type=pathlib.Path)
args=parser.parse_args()
root=pathlib.Path.cwd()
sys.path.insert(0,str(root/'zig-browser-compliance-v5'/'standards'))
from chromium_test262 import reference_tests, chromium_identity
chrome=args.chromium
exe,version,sha=chromium_identity(chrome,'158.0.8127.107')
proof=[
('branded-error-catch', "let code={n:7};try {throw new TypeError('failure',{cause:code});}catch(e){assert.sameValue(e.cause===code && e.name==='TypeError' && e.toString()==='TypeError: failure',true)}"),
('primitive-error-message-and-cause', "assert.sameValue(String(new RangeError(2)),'RangeError: 2');assert.sameValue(Object.hasOwn(new Error(),'message'),false);assert.sameValue(Object.hasOwn(new Error(undefined,{cause:undefined}),'cause'),true);"),
('sparse-search', "const a=[,undefined,NaN,5,5];assert.sameValue(a.indexOf(undefined),1);assert.sameValue(Array(1).includes(undefined),true);assert.sameValue(a.includes(NaN),true);assert.sameValue(a.lastIndexOf(5),4);assert.sameValue(a.lastIndexOf(5,undefined),-1);"),
('borrowed-search-and-metadata', "const o={length:3,1:undefined,2:5};assert.sameValue(typeof Array.prototype.at,'function');assert.sameValue(Array.prototype.indexOf.call(o,undefined),1);assert.sameValue(Array.prototype.at.call(o,-1),5);"),
('copy-shape-and-reference', "const o={n:1};const a=[o,,3];const b=a.slice(0,2).concat(Array.of(9),o);assert.sameValue(b.length===4 && b[0]===o && !(1 in b) && b[2]===9 && b[3]===o,true);"),
('in-place-order-and-holes', "const a=[1,,3];const b=a;assert.sameValue(a.unshift(8),4);assert.sameValue(a.push(9),5);assert.sameValue(a.shift()===8 && a.pop()===9 && a.reverse()===b && !(1 in b),true);a.copyWithin(1,0,2);a.fill(7,2);assert.sameValue(a.join(':'),'3:3:7');")
]
cases=[(name+'.'+mode, ('"use strict";\n' if mode=='strict' else '')+source) for name,source in proof for mode in ('sloppy','strict')]
refs=reference_tests(exe,[dict(id=name,source=source) for name,source in cases])
binary=str(args.harness.resolve(strict=True))
results=[]
for (name,source), ref in zip(cases,refs,strict=True):
 r=subprocess.run([binary,'--phase-json'],input=source.encode(),capture_output=True,check=True,timeout=3)
 native=json.loads(r.stdout)
 good=not r.stderr and native['error_name'] is None and native['phase'] is None and not native['assertion_failed'] and native['assertions']==ref['assertions'] and ref['error'] is None
 results.append(dict(name=name,pass_=good,zig=native,chrome=ref))
report=dict(version=version,chromium_sha256=sha,native_sha256=hashlib.sha256(args.harness.read_bytes()).hexdigest(),passed=sum(row['pass_'] for row in results),total=len(results),results=results)
print(json.dumps(report,indent=2))
if report['passed']!=report['total']: raise SystemExit(1)
