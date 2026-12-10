"""Independent stock Chromium versus public native JS CLI for authored probes."""
from hashlib import sha256
import json
from pathlib import Path
import sys

root = Path(sys.argv[1]).resolve()
native = str(Path(sys.argv[2]).resolve())
output = Path(sys.argv[3])
sys.path.insert(0, str(root/'zig-browser-compliance-v5/standards'))
from chromium_test262 import reference_tests
from chromium_gate import run_zig

chrome=next((root/'chromium-reference-local/browsers').rglob('chrome-headless-shell-linux64/chrome-headless-shell'))
chrome_sha=sha256(chrome.read_bytes()).hexdigest()
assert chrome_sha=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
probes={
 'math-callable-indirect-and-length-descriptor':
   "const f=Math.abs;const d=Object.getOwnPropertyDescriptor(f,'length');f(-8)===8&&d.value===1&&!d.writable&&!d.enumerable&&d.configurable;",
 'math-method-argument-coercion-order':
   "let seen='';const a={valueOf(){seen+='a';return 2;}};const b={valueOf(){seen+='b';return 5;}};Math.max(a,b)===5&&seen==='ab';",
 'number-borrowed-method-preserves-brand':
   "const f=Number.prototype.toFixed;let bad=false;try{f.call('1',2);}catch(e){bad=e instanceof TypeError;}bad&&f.call(new Number(1.25),2)==='1.25';",
 'boolean-first-class-valueof-preserves-brand':
   "const f=Boolean.prototype.valueOf;let bad=false;try{f.call(1);}catch(e){bad=e instanceof TypeError;}bad&&f.call(new Boolean(false))===false;",
 'array-first-class-stable-method-descriptor':
   "const f=[].slice;const d=Object.getOwnPropertyDescriptor(f,'length');f===Array.prototype.slice&&d.value===2&&!d.writable&&!d.enumerable&&d.configurable;",
 'array-like-length-coerced-before-index':
   "let seen='';const input={0:21,length:{valueOf(){seen+='l';return 1;}}};const pos={valueOf(){seen+='p';return 0;}};Array.prototype.at.call(input,pos)===21&&seen==='lp';",
 'array-like-sparse-map-holes-remain-holes':
   "const p={1:2};const input=Object.create(p);input.length=3;const out=Array.prototype.map.call(input,function(x){return x+1;});out.length===3&&!(0 in out)&&out[1]===3&&!(2 in out);",
 'array-like-find-visits-holes':
   "let count=0;let holes=0;Array.prototype.find.call({length:3,1:'x'},function(x){count++;if(x===undefined)holes++;return false;});count===3&&holes===2;",
 'array-like-get-length-abrupt-precedes-callback-validation':
   "let ok=false;const input={};Object.defineProperty(input,'length',{get:function(){throw new RangeError();}});try{Array.prototype.map.call(input,0);}catch(e){ok=e instanceof RangeError;}ok;",
}
fixtures=[dict(id=f'{label}::{mode}',source=('"use strict";\n' if mode=='strict' else '')+src,target=True)
 for label,src in probes.items() for mode in ('sloppy','strict')]
rows=[]
for reference,case in zip(reference_tests(chrome,fixtures),fixtures,strict=True):
    zig=run_zig(native,case['source'])
    rows.append(dict(**case,chromium=reference,zig=zig,match=reference['error'] is None and zig==reference['value']))
report=dict(chromium_sha256=chrome_sha,native_sha256=sha256(Path(native).read_bytes()).hexdigest(),
            modes=len(rows),matches=sum(r['match'] for r in rows),results=rows)
output.write_text(json.dumps(report,indent=2)+'\n')
print(f"{report['matches']}/{report['modes']} paired modes")
assert all(r['chromium']['error'] is None and r['chromium']['value'] == {'kind':'boolean','value':True} for r in rows)
