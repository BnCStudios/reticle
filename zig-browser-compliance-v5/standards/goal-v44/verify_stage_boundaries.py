"""Differential controls for exact SameValue and the protected heap-assertion seam."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
from test262_modes_v16 import run_browser, run_native
from chromium_test262 import chromium_identity

PIN="169bb1606b2fa39589677883e833eb5ebf210cd9"
ASSERT_SHA="206e274ca325eb8a652e3911c3fbd090e2480d11ed7579dc17a5d17a2360ed48"
STA_SHA="1930c54af79455c484799f43e9a28e2b2f15c40d0917c9941ca54e26db243f35"
CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
CONTROLS=(
    ("holes/NaN/BigInt", "assert.compareArray([,NaN,1n],[undefined,NaN,1n]);", True, 1),
    ("negative zero is not positive zero", "assert.compareArray([-0],[+0]);", False, 1),
    ("fresh equal-looking object is not identical", "assert.compareArray([{}],[{}]);", False, 1),
    ("preserved compound value identity", "const preserved={seen:1}; assert.compareArray([preserved],[preserved]); assert.sameValue(preserved,preserved); assert.notSameValue(preserved,{});", True, 3),
    ("global helper delegates one explicit assertion", "assert(compareArray([1],[1]));", True, 1),
    ("global helper returns false, never a verdict that suppresses assert", "assert(compareArray([1],[2]));", False, 1),
)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("repo","harness","chromium","output"):
        p.add_argument("--"+name,type=Path,required=True)
    a=p.parse_args()
    chrome,version,sha=chromium_identity(a.chromium,"158.0.8127.107")
    assert sha==CHROME
    pin={}
    for name,digest in (("assert",ASSERT_SHA),("sta",STA_SHA)):
        raw=subprocess.check_output(["git","-C",str(a.repo),"show",f"{PIN}:harness/{name}.js"])
        assert hashlib.sha256(raw).hexdigest()==digest
        pin[name]=raw.decode()
    cases=[]
    for name,src,expected,n in CONTROLS:
        for mode in ("non_strict","strict"):
            cases.append(dict(id=name+"#"+mode,mode=mode,source=src,expected=expected,count=n))

    bridge=run_browser.__globals__
    baseline=bridge["JAVASCRIPT"]
    start=baseline.index('  function check(condition, name)')
    end=baseline.index('  realm.addEventListener("error"', start)
    # Separately loaded original pinned setup and assertion helper; instrument
    # outside each official function so comparison/failure logic is unchanged.
    original=json.dumps(pin["sta"]+"\n"+pin["assert"],ensure_ascii=True).replace("<","\\u003c")
    setup=r'''
  const setup = realm.document.createElement("script");
  setup.textContent = ORIGINAL_HELPERS;
  realm.document.body.append(setup);
  const official = realm.assert;
  function check(callable, args) {
    assertions++;
    try { return Reflect.apply(callable, official, args); }
    catch (error) { assertionsFailed = true; throw error; }
  }
  const instrumented = (...args) => check(official, args);
  for (const key of Object.keys(official)) {
    if (!["sameValue","notSameValue","compareArray"].includes(key)) {
      instrumented[key] = official[key];
    }
  }
  for (const key of ["sameValue","notSameValue","compareArray"])
    instrumented[key] = (...args) => check(official[key], args);
  realm.assert = instrumented;
'''
    bridge["JAVASCRIPT"]=baseline[:start]+setup.replace("ORIGINAL_HELPERS",original)+baseline[end:]
    try:
        # compareArray failure calls the public assert internally; normalize
        # that single nested call as one top-level observable assertion.
        js=bridge["JAVASCRIPT"]
        js=js.replace("  function check(callable, args) {\n    assertions++;",
                      "  let checkDepth=0;\n  function check(callable,args) {\n    if(checkDepth++===0) assertions++;")
        js=js.replace("catch (error) { assertionsFailed = true; throw error; }",
                      "catch (error) { assertionsFailed = true; throw error; } finally { checkDepth--; }")
        bridge["JAVASCRIPT"]=js
        refs=run_browser(chrome,cases)
    finally:
        bridge["JAVASCRIPT"]=baseline
    rows=[]
    for item,ref in zip(cases,refs,strict=True):
        native=run_native(a.harness.resolve(strict=True),item)
        failed=not item["expected"]
        verified=(native["assertion_failed"]==ref["assertion_failed"]==failed
                  and ref["entered"] and native["assertions"]==ref["assertions"]==item["count"]
                  and native["error_name"]==("HostRejected" if failed else None)
                  and (ref["error"] is not None)==failed)
        rows.append(dict(id=item["id"],pass_=verified,native=native,chromium=ref))
    out=dict(chromium_version=version,native_sha256=hashlib.sha256(a.harness.read_bytes()).hexdigest(),
             chromium_sha256=CHROME,assert_sha256=ASSERT_SHA,verified=sum(r["pass_"] for r in rows),
             total=len(rows),rows=rows)
    a.output.write_text(json.dumps(out,indent=2)+"\n")
    print(f"{out['verified']}/{out['total']} assertion boundary controls")
    return int(out["verified"]!=out["total"])

if __name__=="__main__":
    raise SystemExit(main())
