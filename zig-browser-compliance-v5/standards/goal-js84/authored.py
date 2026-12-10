"""Independent stock Chromium and public Zig CLI differential for authored probes."""
from hashlib import sha256
import json
from pathlib import Path
import sys

root=Path(sys.argv[1]).resolve()
native=str(Path(sys.argv[2]).resolve())
output=Path(sys.argv[3])
sys.path.insert(0,str(root/'zig-browser-compliance-v5/standards'))
from chromium_test262 import reference_tests
from chromium_gate import run_zig
chrome=next((root/'chromium-reference-local/browsers').rglob('chrome-headless-shell-linux64/chrome-headless-shell'))
chrome_sha=sha256(chrome.read_bytes()).hexdigest()
assert chrome_sha=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
probes={
 'math-copy-and-own-descriptor':
   "const f=Math.abs;const d=Object.getOwnPropertyDescriptor(f,'length');f(-8)===8&&d.value===1&&!d.writable&&!d.enumerable&&d.configurable;",
 'math-const-own-frozen':
   "const d=Object.getOwnPropertyDescriptor(Math,'PI');d.value===Math.PI&&!d.writable&&!d.enumerable&&!d.configurable;",
 'math-key-inventory-and-random-shape':
   "const names=Object.getOwnPropertyNames(Math);names.length===45&&names[16]==='f16round'&&names[17]==='fround'&&names[37]==='E'&&typeof Math.random==='function'&&Math.random.length===0;",
 'math-brand-and-prototype':
   "Object.getPrototypeOf(Math)===Object.prototype&&Object.prototype.toString.call(Math)==='[object Math]';",
 'math-alias-descriptor-shared':
   "const f=Math.max;Object.defineProperty(f,'name',{value:'biggest'});Math.max===f&&Math.max.name==='biggest'&&Math.max.length===2;",
 'math-apply-and-direct-coerce-in-order':
   "let seen='';const a={valueOf(){seen+='a';return 2;}};const b={valueOf(){seen+='b';return 5;}};Reflect.apply(Math.max,null,[a,b])===5&&seen==='ab';",
 'math-new-arguments-evaluated-then-typeerror':
   "let ran=0;let thrown=false;try{new Math.sin(ran++);}catch(e){thrown=e instanceof TypeError;}ran===1&&thrown;",
 'math-shape-through-ordinary-own-predicates':
   "Math.abs.hasOwnProperty('length')&&!Math.abs.propertyIsEnumerable('length')&&Math.abs.prototype===undefined;",
 'number-method-identity-and-brand':
   "const f=Number.prototype.toFixed;let bad=false;try{f.call('1',2);}catch(e){bad=e instanceof TypeError;}bad&&f===(1).toFixed&&f.call(new Number(1.25),2)==='1.25';",
 'number-string-radix-through-apply':
   "const f=Number.prototype.toString;f.apply(255,[16])==='ff'&&f.length===1&&f.name==='toString';",
 'boolean-valueof-identity-and-brand':
   "const f=Boolean.prototype.valueOf;let bad=false;try{f.call(1);}catch(e){bad=e instanceof TypeError;}bad&&f===true.valueOf&&f.call(new Boolean(false))===false;",
 'boolean-toString-descriptor':
   "const f=Boolean.prototype.toString;const d=Object.getOwnPropertyDescriptor(f,'name');f.call(1===2)==='false'&&f.length===0&&d.value==='toString'&&d.configurable;",
 'array-slice-own-descriptor-and-identity':
   "const f=[].slice;const d=Object.getOwnPropertyDescriptor(f,'length');f===Array.prototype.slice&&d.value===2&&!d.writable&&!d.enumerable&&d.configurable;",
 'array-length-before-index':
   "let seen='';const input={0:21,length:{valueOf(){seen+='l';return 1;}}};const pos={valueOf(){seen+='p';return 0;}};Array.prototype.at.call(input,pos)===21&&seen==='lp';",
 'array-like-sparse-map-keeps-holes':
   "const p={1:2};const input=Object.create(p);input.length={valueOf(){return 3;}};const out=Array.prototype.map.call(input,function(x){return x+1;});out.length===3&&!(0 in out)&&out[1]===3&&!(2 in out);",
 'array-like-find-visits-holes':
   "let count=0;let holes=0;Array.prototype.find.call({length:3,1:'x'},function(x){count++;if(x===undefined)holes++;return false;});count===3&&holes===2;",
 'array-abrupt-length-before-callback-validation':
   "let ok=false;const input={};Object.defineProperty(input,'length',{get:function(){throw new RangeError();}});try{Array.prototype.map.call(input,0);}catch(e){ok=e instanceof RangeError;}ok;",
 'array-nan-and-negative-length-short-circuit':
   "let calls=0;const f=function(){calls++;};Array.prototype.forEach.call({0:1,length:{valueOf(){return NaN;}}},f);Array.prototype.forEach.call({0:1,length:{valueOf(){return -3;}}},f);calls===0;",
 'array-on-boxed-string-uses-exotic-own-indices':
   "const result=Array.prototype.slice.call('abc',1);result.length===2&&result[0]==='b'&&result[1]==='c';",
 'array-nonconstructor-late-resolution':
   "let ok=false;try{Reflect.construct(function(){},[],Array.prototype.map);}catch(e){ok=e instanceof TypeError;}ok;",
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
raise SystemExit(not all(r['match'] for r in rows))
