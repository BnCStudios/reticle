"""Exact original Test262 JSON grammar with official, digested includes."""
import argparse, hashlib, importlib.util, json, subprocess
from pathlib import Path
import yaml
here=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("extra_closed",here/"extra-closed.py")
x=importlib.util.module_from_spec(spec);spec.loader.exec_module(x)
include="sm/non262-JSON-shell.js"
sha=lambda data:hashlib.sha256(data).hexdigest()
roster={
 "parse-octal-syntax-error":"e2dcc03d903e6c3b0bc2ad1bb114c15340e269304c86ec8fe48a8c841378d5ff",
 "parse-number-syntax":"86e9d28d8b351671d5d241b53f8155ab4b0d997b054102cec06305651a5ad2ce",
 "trailing-comma":"475ff533fe5cd4202ce6c8db3dade436da0740e32536d5cd67a94b0fe57f00a2",
 "parse-syntax-errors-01":"030239dc48b70285fefe1ed0f7b072b466f8c4719d41c4ec1f34a9826e6715a2",
 "parse-syntax-errors-02":"97a58ea27522a9b7aa1adb7a1198cff46f97bce747fa82bb23fbaf96c1adb8cf",
 "parse-syntax-errors-03":"3471036cf38b6258d57efe769b5837ddf751e4ee5b8a5fa5bf2bb991d49f95e7",
}
def main():
    p=argparse.ArgumentParser(__doc__)
    p.add_argument("--native",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    rawhelper=subprocess.check_output(["git","-C",str(x.repo),"show",x.pin+":harness/"+include])
    if sha(rawhelper)!="6e044b591f99d9e7db383c58d2c9d68010aa613c97c06a72f5f0f839bde4204c":raise ValueError("changed upstream include")
    helper=rawhelper.decode()
    names={f"test/staging/sm/JSON/{n}.js":h for n,h in roster.items()}
    chosen=[(n,b) for n,b in x.base.inventory(x.repo) if n in names]
    assert len(chosen)==len(names)
    browser,version,chash=x.base.chromium_identity(next(p for p in Path("chromium-reference-local/browsers").rglob("chrome-headless-shell") if p.is_file()),x.base.CHROMIUM_VERSION)
    if chash!=x.f.it.CHROME_SHA:raise ValueError("wrong pinned Chromium")
    rows=[];details={}
    for name,blob,raw in x.base.all_blobs(x.repo,chosen):
        if sha(raw)!=names[name]:raise ValueError("changed previously reviewed fixture")
        source=raw.decode()
        meta=yaml.safe_load(x.base.META.search(source)[1])
        assert meta.get("includes")==[include] and not (meta.get("flags") or meta.get("negative"))
        count=source.count("testJSONSyntaxError(")*4
        assert count
        modes=["non_strict","strict"]
        details[name]=dict(blob=blob,sha256=sha(raw),modes=modes,includes=[include])
        rows.extend(dict(path=name,id=f"{name}#{mode}",mode=mode,source=source,
                         syntactic_host_assertions=count,includes=[include]) for mode in modes)
    bridge=x.d.array_compare
    install=bridge.install_bridge; native=x.d.native_case
    def count_throws(helpers):
        scope,original=install(helpers+[helper])
        old='["sameValue", "notSameValue", "compareArray"]';js=scope["JAVASCRIPT"]
        if js.count(old)!=1:raise ValueError("checked reference observer changed")
        scope["JAVASCRIPT"]=js.replace(old,'["sameValue", "notSameValue", "compareArray", "throws"]',1)
        return scope,original
    def with_include(binary,row):
        # Runner still adds the canonical strict prefix when required. Original
        # test source follows the genuine, unchanged Test262 include.
        return native(binary,dict(row,source=helper+"\n"+row["source"]))
    bridge.install_bridge=count_throws
    x.d.native_case=with_include
    try: actual=list(x.d.paired(browser,str(a.native.resolve()),rows,x.d.helper_sources(x.repo)))
    finally:
        bridge.install_bridge=install
        x.d.native_case=native
    good={n for n in names if {r["mode"] for r in actual if r["path"]==n and r["zig"]==r["chromium"]=="match" and
          r["expectation"]["assertions"]==r["syntactic_host_assertions"]}>={"strict","non_strict"}}
    report=dict(pin=x.pin,standalone=53832,browser=dict(sha256=chash,version=version),native_sha256=sha(a.native.read_bytes()),
                include_sha256=sha(rawhelper),verified_ids=sorted(good),verified_all_required_modes=len(good),
                admitted_details=details,attempted_modes=len(actual),results=actual)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
    print(sorted(good))
if __name__=="__main__":main()
