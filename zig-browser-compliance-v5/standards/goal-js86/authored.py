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
 'string-own-keys-integer-sort-before-length': "const s=new String('ab');s[9]='i';s.z=6;s[4]='y';Object.getOwnPropertyNames(s).join(',')==='0,1,4,9,length,z'&&Object.keys(s).join(',')==='0,1,4,9,z';",
 'string-utf16-index-vs-code-point': "const d=Object.getOwnPropertyDescriptors(new String('😀'));d.length.value===2&&d[0].value.charCodeAt(0)===55357&&d[1].value.charCodeAt(0)===56832&&d[0].enumerable&&!d[0].configurable&&!d[0].writable;",
 'string-own-define-same-value-and-reject-incompatible': "const s=new String('ab');const accepted=Reflect.defineProperty(s,0,{value:'a',enumerable:true});const denied=Reflect.defineProperty(s,0,{value:'x'});accepted&&!denied&&!Reflect.deleteProperty(s,0)&&s[0]==='a';",
 'string-copy-keeps-order-and-new-descriptors': "const s=new String('a');s.b=4;s[3]='z';const dest=Object.assign({},s);Object.keys(dest).join(',')==='0,3,b'&&dest[3]==='z'&&Object.getOwnPropertyDescriptor(dest,0).writable;",
 'string-descriptor-source-converts-before-mutation': "const out={};let failed=false;try{Object.defineProperties(out,'abc');}catch(e){failed=e instanceof TypeError;}failed&&Object.keys(out).length===0;",
 'array-length-conversion-is-observed-twice': "const a=[1,2,3];let n=0;const len={valueOf(){n++;return n===1?4:2;}};let bad=false;try{Object.defineProperty(a,'length',{value:len});}catch(e){bad=e instanceof RangeError;}bad&&n===2&&a.length===3;",
 'array-length-mutates-between-coercions': "const a=[1,2,3];let n=0;const len={valueOf(){if(++n===2)a[4]=5;return 2;}};Object.defineProperty(a,'length',{value:len});n===2&&a.length===2&&!(4 in a);",
 'array-length-shrink-keeps-higher-deletions-and-readonly-on-failure': "const a=[1,2,3,4];Object.defineProperty(a,2,{configurable:false});let bad=false;try{Object.defineProperty(a,'length',{value:1,writable:false});}catch(e){bad=e instanceof TypeError;}bad&&a.length===3&&!(3 in a)&&!Object.getOwnPropertyDescriptor(a,'length').writable;",
 'actual-array-push-observes-inherited-setter': "let seen=0;const p={};Object.defineProperty(p,0,{set(v){seen=v;}});const a=[];Object.setPrototypeOf(a,p);Array.prototype.push.call(a,7)===1&&a.length===1&&seen===7&&!Object.hasOwn(a,0);",
 'actual-array-pop-reads-getter-before-denied-deletion': "let seen=0;const a=[1,2];Object.defineProperty(a,1,{get(){seen++;return 6;},configurable:false});let bad=false;try{a.pop();}catch(e){bad=e instanceof TypeError;}bad&&seen===1&&a.length===2;",
 'actual-array-shift-honors-write-then-abrupt-delete': "let seen=0;const a=[1,2];Object.defineProperty(a,0,{set(v){seen=v;}});Object.defineProperty(a,1,{configurable:false});let bad=false;try{a.shift();}catch(e){bad=e instanceof TypeError;}bad&&seen===2&&a.length===2;",
 'reverse-delete-precedes-denied-creation': "const a=[5,,,];Object.preventExtensions(a);let bad=false;try{a.reverse();}catch(e){bad=e instanceof TypeError;}bad&&!Object.hasOwn(a,0)&&!Object.hasOwn(a,2);",
 'array-fill-coercion-can-lock-destination': "const a=[1,2,3];let denied=false;const start={valueOf(){Object.defineProperty(a,1,{writable:false});return 0;}};try{a.fill(7,start);}catch(e){denied=e instanceof TypeError;}denied&&a[0]===7&&a[1]===2&&a[2]===3;",
 'ordinary-constructor-this-prototype-and-return-override': "function C(x){this.x=x;if(x===2)return {replacement:true};}C.prototype.z=4;const a=new C(1);const b=new C(2);a.x===1&&a.z===4&&a.constructor===C&&(a instanceof C)&&b.replacement&&!(b instanceof C);",
 'ordinary-constructor-live-prototype-replacement': "const C=function(){};const old=new C();C.prototype={y:5};const item=new C();item.y===5&&Object.getPrototypeOf(item)===C.prototype&&!(old instanceof C)&&(item instanceof C)&&C.name==='C';",
 'ordinary-constructor-falls-back-for-primitive-prototype': "function C(){}C.prototype=123;const x=new C();let bad=false;try{x instanceof C;}catch(e){bad=e instanceof TypeError;}bad&&Object.getPrototypeOf(x)===Object.prototype;",
 'reflect-construct-live-new-target-prototype-after-arg-getter': "function C(x){this.x=x;}function N(){}const args={length:1};Object.defineProperty(args,0,{get(){N.prototype={a:8};return 7;}});const result=Reflect.construct(C,args,N);result.x===7&&result.a===8&&(result instanceof N)&&!(result instanceof C);",
 'arrow-is-not-constructor-before-reading-argument-list': "const fn=()=>1;let reads=0;const args={};Object.defineProperty(args,'length',{get(){reads++;return 0;}});let bad=false;try{Reflect.construct(fn,args);}catch(e){bad=e instanceof TypeError;}bad&&reads===0&&fn.name==='fn';",
 'function-own-method-keeps-callable-receiver': "function f(){}; f.call=function(){return this===f;};f.call();",
 'function-define-properties-honors-live-descriptor-source': "function f(x){};f.x={value:5};const o=Object.defineProperties({},f);o.x===5&&!Object.getOwnPropertyDescriptor(o,'x').writable;",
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
