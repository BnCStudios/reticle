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
"side effects stop across the entire chain":"let n=0; const v=null?.[++n].m(++n).value; v===undefined&&n===0;",
"ordinary value after a skipped intermediate":"let n=0; const v={p:null}?.p?.(++n).value; v===undefined&&n===0;",
"live getter and correct method receiver":"const a={mark:42};let n=0; Object.defineProperty(a,'f',{get:function(){n++;return function(){return this.mark;}}}); (a?.f)?.()===42&&n===1;",
"comma operator clears the receiver":"const a={f:function(){'use strict';return this===undefined;}}; (0,a?.f)?.();",
"conditional operator clears the receiver":"const a={f:function(){'use strict';return this===undefined;}}; (true?a?.f:null)?.();",
"establish a new chain with grouping":"const a={b:null}; (a?.b)?.x===undefined;",
"noncallable must evaluate argument before throwing":"let n=0;try{({m:7}).m?.(++n);}catch(e){if(!(e instanceof TypeError)) n=0;} n===1;",
"active missing intermediate throws":"let n=0;try{({p:null})?.p.q;}catch(e){if(e instanceof TypeError)n=1;}n===1;",
"escaped keys are normalized":"let n={length:4}; n?.l\\u{0065}ngth===4;",
"number lookahead retains ternary syntax":"true ?.30 : false;",
"unnamed callable gets target name only in named evaluation":"let a=1;let b=0;let c; a&&=function(){};b||=()=>{};c??=class{};a.name==='a'&&b.name==='b'&&c.name==='c';",
"non-name values and skipped logical right-hand side":"let a=0;let n=0;let b=1;a&&=(++n);b&&=(0,function(){});a===0&&b.name===''&&n===0;",
"script-visible ReferenceError preserves left binding":"let a=1;try{a&&=missing;}catch(e){if(!(e instanceof ReferenceError))a=0;}a===1;",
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
