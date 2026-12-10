"""Run authored integration cases against the public native CLI and pinned Chromium."""
import hashlib, json, subprocess, sys
from pathlib import Path
root,cli,out=map(Path,sys.argv[1:])
sys.path.insert(0,str(root/"zig-browser-compliance-v5/standards"))
from chromium_test262 import reference_tests
chrome=next((root/"chromium-reference-local/browsers").rglob("chrome-headless-shell-linux64/chrome-headless-shell"))
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert sha(chrome)=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
checks={
    "unique despite equal descriptions":"let a=Symbol('x');let b=Symbol('x');typeof a==='symbol'&&a!==b&&a.description===b.description;",
    "stable registry and true string keys":"let a=Symbol.for('k');a===Symbol.for('k')&&Symbol.keyFor(a)==='k'&&Symbol.keyFor(Symbol('k'))===undefined;",
    "wrapped identity and description primitive":"let a=Symbol('demo');let w=Object(a);w.valueOf()===a&&w.description==='demo'&&w.toString()==='Symbol(demo)';",
    "explicit String vs ordinary string coercion":"let a=Symbol('k');let n=0;try{''+a}catch(e){if(e instanceof TypeError)n++;}try{Number(a);}catch(e){if(e instanceof TypeError)n++;}n===2&&String(a)==='Symbol(k)';",
    "well-known symbol descriptors are not mutable":"let d=Object.getOwnPropertyDescriptor(Symbol,'iterator');typeof d.value==='symbol'&&d.value===Symbol.iterator&&!d.writable&&!d.enumerable&&!d.configurable;",
    "ordered reflective keys and disjoint string names":"let a=Symbol('a');let b=Symbol('b');let o={b:1};o[a]=2;o[2]=3;o[b]=4;o[1]=5;let k=Reflect.ownKeys(o);k.length===5&&k[0]==='1'&&k[1]==='2'&&k[2]==='b'&&k[3]===a&&k[4]===b&&Object.keys(o).length===3;",
    "ordinary inherited data, read, mutation and deletion":"let a=Symbol();let p={};p[a]=4;let o=Object.create(p);let before=o[a];o[a]=5;let own=Object.hasOwn(o,a);delete o[a];before===4&&own&&!Object.hasOwn(o,a)&&o[a]===4;",
    "symbol properties are omitted from for-in and JSON":"let a=Symbol();let o={keep:1,gone:Symbol()};o[a]=9;let keys='';for(let k in o){keys+=k;}keys==='keepgone'&&JSON.stringify(o)==='{\"keep\":1}'&&JSON.stringify(Object(a))==='{}';",
    "symbol is a Map key and a Set value without coercion":"let a=Symbol();let b=Symbol();let m=new Map();m.set(a,5);let s=new Set();s.add(a);s.add(b);m.get(a)===5&&!m.has(b)&&s.size===2;",
    "Object.assign retains enumerable symbol keys":"let a=Symbol();let o={};o[a]=5;let target=Object.assign({},o);Object.getOwnPropertySymbols(target)[0]===a&&target[a]===5;",
    "actual computed symbol hooks receive their receivers":"let a=Symbol();let o={x:2};o[Symbol.toPrimitive]=function(h){return h==='string'?a:this.x;};let dst={};dst[o]=7;dst[a]===7&&Number(o)===2;",
    "live custom toStringTag getter and omission fallback":"let a={};Object.defineProperty(a,Symbol.toStringTag,{get:function(){return 'Custom';}});Object.prototype.toString.call(a)==='[object Custom]'&&Object.prototype.toString.call(Symbol())==='[object Symbol]';",
    "strict writes to a Symbol primitive throw":"let a=Symbol();let n=0;try{(function(){'use strict';a.foo=7;})();}catch(e){if(e instanceof TypeError)n++;}n===1&&a.foo===undefined;",
    "new Symbol exposes branded rejection":"let n=0;try{new Symbol();}catch(e){if(e instanceof TypeError)n++;}try{new Symbol.for('key');}catch(e){if(e instanceof TypeError)n++;}n===2;",
    "public symbol value does not expose identity":"Symbol('boundary');",
}
rows=[dict(id=name,source=source,target=True) for name,source in checks.items()]
reference=reference_tests(chrome,rows)
for row,ref in zip(rows,reference,strict=True):
  p=subprocess.run([str(cli),"eval"],input=row["source"].encode(),capture_output=True,timeout=5)
  native=json.loads(p.stdout) if p.returncode==0 else {"stderr":p.stderr.decode(),"exit":p.returncode}
  row.update(native=native,chromium=ref,match=ref.get("error")==None and ref.get("value")==native)
report=dict(chromium_sha256=sha(chrome),cli_sha256=sha(cli),authored_total=len(rows),authored_matches=sum(r["match"] for r in rows),rows=rows)
out.write_text(json.dumps(report,indent=2)+"\n")
print(report["authored_matches"],"/",report["authored_total"])
for row in rows:
 if not row["match"]: print(row)
