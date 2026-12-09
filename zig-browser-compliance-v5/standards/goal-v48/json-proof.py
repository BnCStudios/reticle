"""Fresh exact pinned Test262 proof for descriptor batches and guarded helper."""
from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path
import json
import os
import re
import subprocess

from playwright.sync_api import sync_playwright

HERE=Path(__file__).resolve()
ROOT=next(p for p in HERE.parents if (p/"zig-browser-compliance-v5"/"standards"/"harness.zig").is_file())
PIN="169bb1606b2fa39589677883e833eb5ebf210cd9"
CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
INSTALL=r"""({source,helper,strict})=>{
 const results={assertions:0, assertion_failed:false, error:null};
 const frame=document.createElement('iframe'); document.body.appendChild(frame);
 const realm=frame.contentWindow;
 function fail(v){results.assertions++; if(!v){results.assertion_failed=true;throw new realm.Error('assert');}}
 realm.assert=Object.assign(value=>fail(value===true),{sameValue(a,b){fail(Object.is(a,b));},notSameValue(a,b){fail(!Object.is(a,b));},throws(type,op){let thrown=false;try{op();}catch(e){thrown=e!==null&&typeof e==='object'&&e.constructor===type;}fail(thrown);}});
 realm.Test262Error=realm.Error;
 realm.addEventListener('error',e=>{results.error=e.error?.name||'Unknown';e.preventDefault();});
 function add(src){const tag=realm.document.createElement('script');tag.textContent=src;realm.document.body.appendChild(tag);}
 if(helper)add(helper);
 add((strict?'"use strict";\n':'')+source);
 frame.remove();
 return results;
}"""

def hash_(raw): return sha256(raw).hexdigest()
def git(path):
    return subprocess.check_output(["git","-C",str(ROOT/"wide-test262-source"),"show",PIN+":"+path],
                  env={**os.environ,"GIT_NO_LAZY_FETCH":"1"},timeout=10)
def main():
    p=ArgumentParser(description=__doc__)
    p.add_argument("--native",type=Path,required=True)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--prior",type=Path)
    p.add_argument("--object-subtree",action="store_true")
    p.add_argument("--accessor-only",action="store_true",help="Share full Object census but only run untouched accessor-bearing source")
    a=p.parse_args()
    assert hash_(a.chromium.read_bytes())==CHROME
    helper=git("harness/propertyHelper.js")
    assert hash_(helper).startswith("e2c648048dd2")
    subtrees=(("test/built-ins/Object",) if a.object_subtree else
              ("test/built-ins/JSON",))
    paths=subprocess.check_output(["git","-C",str(ROOT/"wide-test262-source"),"ls-tree","-r","--name-only",PIN,*subtrees],text=True).splitlines()
    roster=[]; cases=[]
    for path in paths:
        raw=git(path); source=raw.decode(); front,sep,code=source.partition("---*/")
        record={"path":path,"exact_sha256":hash_(raw)}
        roster.append(record)
        if not sep: record["exclusion"]="no Test262 front matter";continue
        if a.accessor_only and not re.search(r"\b(?:get|set)\s*:\s*(?:function|[a-zA-Z_$])|\b(?:get|set)\s+[A-Za-z_$][\w$]*\s*\(",code):
            record["exclusion"]="no accessor descriptor or shorthand in unchanged test body";continue
        def field(name):
            return re.search(r"(?m)^"+name+r":[ \t]*(.*)",front)
        if field("negative") or (field("flags") and field("flags")[1].strip() not in {"[onlyStrict]","[noStrict]"}):
            record["exclusion"]="non-default harness/negative";continue
        if field("includes") and field("includes")[1].strip()!="[propertyHelper.js]":
            record["exclusion"]="unsupported official includes";continue
        if field("features"):
            fs={f.strip() for f in field("features")[1].strip().strip("[]").split(",")}
            if fs-{"Reflect","Object.getOwnPropertyDescriptors","Object.is","Object.fromEntries","array-grouping","Object.groupBy","json-parse-with-source","well-formed-json-stringify","BigInt","Array.prototype.includes"}:
                record["exclusion"]="unimplemented feature: "+", ".join(sorted(fs-{"Reflect","Object.getOwnPropertyDescriptors","Object.is","Object.fromEntries","array-grouping","Object.groupBy","json-parse-with-source","well-formed-json-stringify","BigInt","Array.prototype.includes"}));continue
        body=re.sub(r"(?m)//[^\n]*","",code)
        if re.search(r"\b(?:eval|Function|document|import|fetch|window|globalThis|XMLHttpRequest|WebSocket|Worker|navigator|location|constructor|setTimeout|setInterval|indexedDB)\b",body):
            record["exclusion"]="outside offline closed fixture safety envelope";continue
        strict=field("flags")[1].strip() if field("flags") else None
        modes=("strict",) if strict=="[onlyStrict]" else ("sloppy",) if strict=="[noStrict]" else ("sloppy","strict")
        record["modes"]=list(modes)
        for mode in modes: cases.append((path,mode,bool(field("includes")),raw))
    rows=[]
    with sync_playwright() as pw,pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True) as browser:
        assert browser.version=="158.0.8127.107"
        with browser.new_context(offline=True,service_workers="block") as cx:
            denied=[]
            def route(r): denied.append(r.request.url);r.abort()
            cx.route("**/*",route)
            page=cx.new_page();page.set_content("<!doctype html><body>",timeout=60000)
            for name,mode,needs,raw in cases:
                payload={"source":raw.decode(),"helper":helper.decode() if needs else None,"strict":mode=="strict"}
                observed=page.evaluate(INSTALL,payload)
                args=["--phase-json"]+(["--property-helper"] if needs else [])
                script=(b'"use strict";\n' if mode=="strict" else b"")+raw
                def attempt(executable):
                    try:
                        run=subprocess.run([str(executable.resolve()),*args],input=script,capture_output=True,timeout=20)
                        n=json.loads(run.stdout) if run.returncode==0 and not run.stderr else {"infra_error":run.returncode}
                    except (subprocess.TimeoutExpired, json.JSONDecodeError):
                        n={"infra_error":"timeout or invalid runner JSON"}
                    match=(observed["error"]==n.get("error_name")==None and observed["assertions"]==n.get("assertions")
                           and not observed["assertion_failed"] and n.get("assertion_failed")==False and observed["assertions"]>0)
                    return n,match
                current,match=attempt(a.native)
                prior,prior_match=attempt(a.prior) if a.prior else (None,None)
                rows.append({"path":name,"mode":mode,"exact_sha256":hash_(raw),"property_helper":needs,
                             "chromium":observed,"native":current,"match":match,"prior":prior,"prior_match":prior_match})
            assert not denied,denied
    good={r["path"] for r in roster if "modes" in r and all(any(x["path"]==r["path"] and x["mode"]==mode and x["match"] for x in rows) for mode in r["modes"])}
    old={r["path"] for r in roster if "modes" in r and all(any(x["path"]==r["path"] and x["mode"]==mode and x["prior_match"] for x in rows) for mode in r["modes"])}
    data={"test262_revision":PIN,"license_sha256":hash_(git("LICENSE")),"helper_sha256":hash_(helper),
          "native_sha256":hash_(a.native.read_bytes()),"chromium_sha256":CHROME,"roster":roster,"runs":rows,"whole_files_matched":sorted(good),
          "prior_sha256":hash_(a.prior.read_bytes()) if a.prior else None,"prior_whole_files_matched":sorted(old),
          "gained_whole_files":sorted(good-old) if a.prior else None,"lost_whole_files":sorted(old-good) if a.prior else None}
    a.output.write_text(json.dumps(data,indent=2)+"\n")
    print(f"{len(good)}/{len(paths)} whole files, {sum(x['match'] for x in rows)}/{len(rows)} attempted modes")

if __name__=="__main__":
    main()
