"""Independent public CLI vs pinned Chromium through reviewed authored semantics."""
from hashlib import sha256
import json
from pathlib import Path
import sys
root=Path(sys.argv[1]).resolve()
native=str(Path(sys.argv[2]).resolve())
out=Path(sys.argv[3])
sys.path.insert(0,str(root/'zig-browser-compliance-v5/standards'))
from chromium_test262 import reference_tests
from chromium_gate import run_zig
chrome=next((root/'chromium-reference-local/browsers').rglob('chrome-headless-shell-linux64/chrome-headless-shell'))
chrome_sha=sha256(chrome.read_bytes()).hexdigest()
assert chrome_sha=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
probes={
 'static-array-and-object-own-constructor-key-order':
   "const obj=Object.getOwnPropertyNames(Object);const arr=Object.getOwnPropertyNames(Array);"
   "obj.length===26&&obj[0]==='length'&&obj[7]==='getOwnPropertySymbols'&&obj[25]==='groupBy'&&arr.join(',')==='length,name,prototype,isArray,from,fromAsync,of';",
 'Object-static-methods-are-aliasable-and-indirectly-callable':
   "const f=Object.fromEntries;const o=f([['a',3]]);o.a===3&&f===Object.fromEntries&&f.name==='fromEntries'&&f.length===1;",
 'Object-static-properties-observe-live-direct-mutations':
   "const C=Object;const prior=C.keys;Object.defineProperty(C,'keys',{value:function(){return ['changed'];}});"
   "Object.keys({})[0]==='changed'&&C.keys({})[0]==='changed'&&prior({x:1})[0]==='x';",
 'Object-prototype-callable-own-descriptor':
   "const f=Object.prototype.hasOwnProperty;const meta=Object.getOwnPropertyDescriptor(f,'length');"
   "f.call({x:1},'x')&&meta.value===1&&!meta.writable&&!meta.enumerable&&meta.configurable;",
 'Array-static-method-ordinary-properties':
   "const d=Object.getOwnPropertyDescriptor(Array,'of');const f=d.value;"
   "d.writable&&!d.enumerable&&d.configurable&&f.length===0&&Array.isArray(f(3,4))&&f(3,4)[1]===4;",
 'Array-from-and-array-of-well-scoped-borrowed-calls':
   "const f=Array.from;const o=Array.of;f.call(null,[4,8],function(x){return x+1;})[1]===9&&o.call(Array,6)[0]===6;",
 'Number-alias-identity-and-native-descriptors':
   "const f=Number.parseFloat;const g=parseInt;const d=Object.getOwnPropertyDescriptor(g,'length');"
   "f===parseFloat&&g===Number.parseInt&&f('4.25z')===4.25&&g('ff',16)===255&&d.value===2;",
 'String-fromCodePoint-borrowed-and-branded-error':
   "const f=String.fromCodePoint;let bad=false;try{f(0x110000);}catch(e){bad=e instanceof RangeError;}"
   "bad&&f.call(null,65)==='A'&&f.name==='fromCodePoint';",
 'JSON-borrowed-coercion-and-namespace-brand':
   "const parse=JSON.parse;const stringify=JSON.stringify;"
   "parse.call(null,'4')===4&&stringify([4,5])==='[4,5]'&&Object.prototype.toString.call(JSON)==='[object JSON]';",
 'new-known-nonconstructor-evaluates-arguments':
   "let n=0;let bad=0;try{new Object.keys(n++);}catch(e){if(e instanceof TypeError)bad++;}"
   "try{new parseInt(n++);}catch(e){if(e instanceof TypeError)bad++;}n===2&&bad===2;",
 'generic-push-and-pop-observe-prototype-setters':
   "let text='';const p={};Object.defineProperty(p,'2',{set:function(x){text+=x;}});"
   "const o=Object.create(p);o.length=2;const n=Array.prototype.push.call(o,'x');const v=Array.prototype.pop.call(o);"
   "n===3&&v===undefined&&text==='x'&&o.length===2&&!Object.hasOwn(o,2);",
 'generic-unshift-keeps-sparse-elements':
   "const o={1:'b',3:'d',length:4};const n=Array.prototype.unshift.call(o,'x');"
   "n===5&&o[0]==='x'&&!(1 in o)&&o[2]==='b'&&!(3 in o)&&o[4]==='d'&&o.length===5;",
 'generic-shift-honors-abrupt-delete-and-prior-writes':
   "const o={0:'a',length:2};Object.defineProperty(o,'1',{value:'b',configurable:false});"
   "let denied=false;try{Array.prototype.shift.call(o);}catch(e){denied=e instanceof TypeError;}"
   "denied&&o[0]==='b'&&o[1]==='b'&&o.length===2;",
 'generic-reverse-with-upper-only-property':
   "const o={2:'c',length:3};const ans=Array.prototype.reverse.call(o);ans===o&&o[0]==='c'&&!(1 in o)&&!(2 in o);",
 'generic-fill-ordinary-set-keeps-previous-write-on-abrupt':
   "const o={0:'a',length:3};Object.defineProperty(o,'1',{value:'b',writable:false});"
   "let bad=false;try{Array.prototype.fill.call(o,'x');}catch(e){bad=e instanceof TypeError;}"
   "bad&&o[0]==='x'&&o[1]==='b'&&!(2 in o);",
 'generic-copyWithin-overlap-and-holes':
   "const o={0:'a',2:'c',length:4};Array.prototype.copyWithin.call(o,1,0,3);"
   "o[0]==='a'&&o[1]==='a'&&!(2 in o)&&o[3]==='c';",
 'generic-splice-sparse-deletion-and-length-update':
   "const o={1:'a',3:'b',length:4};const cut=Array.prototype.splice.call(o,0,2,'x');"
   "cut.length===2&&!(0 in cut)&&cut[1]==='a'&&o.length===3&&o[0]==='x'&&!(1 in o)&&o[2]==='b'&&!(3 in o);",
 'generic-sort-reads-inherited-and-deletes-own-tail':
   "const o=Object.create({1:'b'});o[0]='c';o[3]='a';o.length=4;const r=Array.prototype.sort.call(o);"
   "r===o&&o[0]==='a'&&o[1]==='b'&&o[2]==='c'&&!Object.hasOwn(o,3)&&o.length===4;",
 'generic-sort-validates-comparator-before-length':
   "const o={};let calls=0;Object.defineProperty(o,'length',{get:function(){calls++;return 2;}});"
   "let bad=false;try{Array.prototype.sort.call(o,5);}catch(e){bad=e instanceof TypeError;}bad&&calls===0;",
 'generic-pop-empty-still-sets-length':
   "const o={};Object.defineProperty(o,'length',{value:0,writable:false});"
   "let bad=false;try{Array.prototype.pop.call(o);}catch(e){bad=e instanceof TypeError;}bad;",
}
cases=[dict(id=f'{name}::{mode}',source=('"use strict";\n' if mode=='strict' else '')+src,target=True)
       for name,src in probes.items() for mode in ['sloppy','strict']]
rows=[]
for c,ref in zip(cases,reference_tests(chrome,cases),strict=True):
 result=run_zig(native,c['source'])
 rows.append(dict(**c,chromium=ref,zig=result,match=ref['error'] is None and ref['value']==result))
report=dict(chromium_sha256=chrome_sha,native_sha256=sha256(Path(native).read_bytes()).hexdigest(),
            modes=len(rows),matches=sum(r['match'] for r in rows),results=rows)
out.write_text(json.dumps(report,indent=2)+'\n')
print(f"{report['matches']}/{report['modes']} authored paired modes")
for row in rows:
 if not row['match']: print(row['id'],row['chromium'],row['zig'])
raise SystemExit(not all(r['match'] for r in rows))
