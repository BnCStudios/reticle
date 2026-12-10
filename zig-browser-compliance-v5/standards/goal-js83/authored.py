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
 'generic-ascii-number-receiver':"String.prototype.charAt.call(12345,2);",
 'inherits-getter-for-string-receiver':"const p={};Object.defineProperty(p,'toString',{get:function(){return function(){return 'hello';};}});String.prototype.at.call(Object.create(p),-2);",
 'borrowed-apply-real-arguments':"const f='abc'.concat;f.apply('xy',[1,'z']);",
 'unbound-is-not-null-safe':"const f='abc'.concat;let ok=false;try{f(1);}catch(e){ok=e instanceof TypeError;}ok;",
 'boxed-brand-and-prototype-direct':"String.prototype.toString() + String.prototype.valueOf.call(new String('t')) + String.prototype.slice(0);",
 'wrong-primitive-brand-rejected':"let ok=false;try{String.prototype.toString.call(15);}catch(e){ok=e instanceof TypeError;}ok;",
 'generic-receiver-search-position-evaluation-order':
   "let o='';const r={toString(){o+='r';return 'abc';}};const q={toString(){o+='q';return 'a';}};"
   "const p={valueOf(){o+='p';return 0;}};String.prototype.includes.call(r,q,p);o;",
 'string-split-zero-still-coerces-separator':
   "let n=0;const q={toString(){n++;return ':';}};const a=String.prototype.split.call('a:b',q,0);"
   "n===1&&a.length===0;",
 'pad-too-short-skips-fill':"let n=0;const f={toString(){n++;return '.';}};('long'.padStart(1,f)==='long')&&n===0;",
 'negative-repeat-throws-rangeerror':"let ok=false;try{'a'.repeat(-1);}catch(e){ok=e instanceof RangeError;}ok;",
 'infinite-repeat-check-precedes-empty-string':"let ok=false;try{''.repeat(Infinity);}catch(e){ok=e instanceof RangeError;}ok;",
 'bigint-index-throws-real-typeerror':"let ok=false;try{'ab'.slice(0,1n);}catch(e){ok=e instanceof TypeError;}ok;",
 'utf16-high-low-and-astral-length':r"const s='\uD83D\uDC1D';s.length===2&&s.charCodeAt(1)===0xDC1D&&s.codePointAt(0)===0x1F41D;",
 'unpaired-surrogate-wellformedness':r"!String.prototype.isWellFormed.call('\uD800')&&String.prototype.toWellFormed.call('\uD800')==='\uFFFD';",
 'trim-aliases-are-same-natives':"String.prototype.trimLeft===String.prototype.trimStart&&String.prototype.trimRight===String.prototype.trimEnd;",
 'descriptor-metadata-mutation-through-alias':
   "const a=String.prototype.slice;const b='abc'.slice;const d=Object.getOwnPropertyDescriptor(a,'length');"
   "Object.defineProperty(a,'length',{value:5});a===b&&d.value===2&&!d.enumerable&&!d.writable&&d.configurable&&b.length===5;",
 'method-is-not-new-target':"let ok=false;try{Reflect.construct(function(){},[],String.prototype.at);}catch(e){ok=e instanceof TypeError;}ok;",
 'direct-constructor-rejected-after-arguments-evaluated':
   "let x=0;let ok=false;try{new String.prototype.at(x++);}catch(e){ok=e instanceof TypeError;}ok&&x===1;",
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
