"""Compare reviewed, offline JS probes through public native eval versus Chromium."""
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

chrome = next((root/'chromium-reference-local/browsers').rglob('chrome-headless-shell-linux64/chrome-headless-shell'))
chrome_sha = sha256(chrome.read_bytes()).hexdigest()
assert chrome_sha == 'b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
probes = {
    'assignment-and-call-separators': 'let x=0; function f(a,b){return a*100+b;} x=1,x+=2; f((x++,x),x);',
    'computed-member-and-array-separators': "let x=0;const a=[(x=5,7),9];const o={k:2};a[0]+a[1]+o[(x++,'k')]+x;",
    'return-read': 'function f(){let x=0;return x=8,x++;}f();',
    'control-flow-and-loop-update': "let i=0,j=0,r=0;for(i=0,j=1;r=i,i<3;i++,j+=2){r+=99;}"
        "if(false){i=9,j=9;}switch((r=3,j)){case (r=4,7):r++;break;}i===3&&j===7&&r===5;",
    'left-abrupt-no-right-evaluation': "let x=0;function fail(){throw 9;}try{x=1,fail(),x=2;}catch(e){x+=e;}x;",
    'comma-result-not-reference': "const o={f:function(){'use strict';return this===undefined;}};(0,o.f)();",
    'throw-sequence': 'let x=0;try{throw x=2,7;}catch(e){x+=e;}x;',
    'grouped-trailing-comma-is-invalid': '(1,);',
    'unparenthesized-object-value-comma-is-not-a-sequence': 'const o={x:1,2};',
    'accessors-own-inherited-no-call': "let n=0;const own={};Object.defineProperty(own,'x',"
        "{get:function(){n++;return 7;},enumerable:true});const other=Object.create(own);"
        "Object.hasOwn(own,'x')&&!Object.hasOwn(other,'x')&&own.propertyIsEnumerable('x')&&n===0;",
    'string-utf16-enumerable-and-length': r"const s='\uD83D\uDC1D';const p=Object.prototype;"
        "Object.hasOwn(s,1)&&!Object.hasOwn(s,2)&&p.propertyIsEnumerable.call(s,1)&&"
        "Object.hasOwn(s,'length')&&!p.propertyIsEnumerable.call(s,'length');",
    'array-own-hole-length-descriptors': "const a=[,7];a.hasOwnProperty('length')&&!a.propertyIsEnumerable('length')&&"
        "!a.hasOwnProperty(0)&&a.hasOwnProperty(1);",
    'native-builtin-coercion-order': "let n=0;let errors=0;const key={toString:function(){n++;return 'length';}};"
        "try{Object.hasOwn(null,key);}catch(e){if(e instanceof TypeError) errors++;}"
        "try{Object.prototype.hasOwnProperty.call(null,key);}catch(e){if(e instanceof TypeError) errors++;}"
        "try{Object.prototype.propertyIsEnumerable.call(null,key);}catch(e){if(e instanceof TypeError) errors++;}"
        "n===2&&errors===3;",
    'number-and-boolean-wrappers-have-no-own-properties': "Object.hasOwn(1,'valueOf')||Object.hasOwn(false,'length');",
}
cases = [
    dict(id=f'{key}::{mode}',source=('"use strict";\n' if mode=='strict' else '')+src,target=True)
    for key, src in probes.items() for mode in ('sloppy', 'strict')
]
rows = []
for reference, case in zip(reference_tests(chrome, cases), cases, strict=True):
    zig = run_zig(native, case['source'])
    if reference['error'] == 'SyntaxError':
        match = zig == {'error':'zig-js-core: InvalidSyntax','exit':1,'partial_stdout':''}
    else:
        match = reference['error'] is None and zig == reference['value']
    refusal = reference['error']=='SyntaxError' and zig == {'error':'zig-js-core: UnsupportedSyntax','exit':1,'partial_stdout':''}
    rows.append(dict(**case, chromium=reference, zig=zig, match=match, native_unclassified_refusal=refusal))
report = dict(chromium_sha256=chrome_sha,native_sha256=sha256(Path(native).read_bytes()).hexdigest(),
              modes=len(rows), matches=sum(r['match'] for r in rows), results=rows)
output.write_text(json.dumps(report,indent=2)+'\n')
print(f"{report['matches']}/{report['modes']} paired modes")
raise SystemExit(not all(r['match'] or r['native_unclassified_refusal'] for r in rows))
