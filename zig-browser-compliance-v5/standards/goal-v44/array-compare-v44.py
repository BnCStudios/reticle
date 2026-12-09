"""Exact sealed Array cases with canonical compareArray/assert.compareArray semantics."""
import argparse
from collections import Counter, defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess

spec=importlib.util.spec_from_file_location("sealed_v44_callbacks",Path(__file__).with_name("array-callback-v44.py"))
callback=importlib.util.module_from_spec(spec)
spec.loader.exec_module(callback)
base=callback.base
Refusal=base.Refusal
HARNESS_SHA={"sta.js":"1930c54af79455c484799f43e9a28e2b2f15c40d0917c9941ca54e26db243f35",
             "assert.js":"206e274ca325eb8a652e3911c3fbd090e2480d11ed7579dc17a5d17a2360ed48",
             "compareArray.js":"3330423fe116cd96db70077d194471319ae9767ba1c8e2f73d7c133c5204509d"}


class CompareArray(callback.Callbacks):
    def __init__(self,source,negative=None,extra_asserts=True):
        super().__init__(source,negative,extra_asserts)
        self.compare_calls=0
        self.assert_array_bindings=set()
        if "compareArray" in self.functions:
            raise Refusal("compare_helper_cannot_be_rebound")

    def declare_name(self, *, parameter=False):
        if self.peek()=="compareArray":
            raise Refusal("compare_helper_cannot_be_rebound")
        return super().declare_name(parameter=parameter)

    def proven_array_arg(self,depth):
        begin=self.i
        lead=self.peek()
        if (len(self.scopes)==1 and self.peek(1) in {",",")"} and
            (lead in self.assert_array_bindings or self.proven_local(lead,False))):
            self.i+=1
            return
        result=self.expr(depth+1)
        if result=="array-object":
            return
        if lead=="[" and result=="aggregate" and self.literal_end(begin,False)==self.i:
            return
        raise Refusal("compare_argument_not_proven_own_array")

    def compare_args(self,depth,allow_message):
        self.need("(")
        self.proven_array_arg(depth)
        self.need(",")
        self.proven_array_arg(depth)
        if allow_message and self.take(",") and self.peek()!=")":
            self.expr(depth+1)
        self.need(")")
        self.compare_calls+=1
        self.tags.add("pinned-compareArray")

    def atom(self,depth,allow_missing=False):
        if self.peek()=="compareArray":
            if self.peek(1)!="(":
                raise Refusal("unapproved_compare_helper_value")
            self.i+=1
            self.compare_args(depth,False)
            return "primitive"
        return super().atom(depth,allow_missing)

    def assertion(self):
        if [self.peek(j) for j in range(3)]==["assert",".","compareArray"]:
            self.i+=3
            self.compare_args(0,True)
            self.asserts+=self.assertion_multiplier
            self.semicolon()
            return
        return super().assertion()

    def statement(self,top,depth):
        if self.peek() in {"var","let","const"} and len(self.scopes)==1:
            self.cost[self.scopes[-1]]+=1
            kind=self.peek()
            self.i+=1
            while True:
                name=self.declare_name()
                self.assert_array_bindings.discard(name)
                if self.take("="):
                    style=self.inline_start()
                    if style:
                        self.inline_binding_scopes[name]=self.inline(style,depth+1)
                        self.known_callable_bindings.add(name)
                    else:
                        begin=self.i
                        result=self.expr()
                        if result=="array-object" or (result=="aggregate" and self.ts[begin][1]=="[" and self.literal_end(begin,False)==self.i):
                            self.assert_array_bindings.add(name)
                elif kind=="const":
                    raise Refusal("const_initializer")
                if not self.take(","):
                    break
            self.semicolon()
            return
        return super().statement(top,depth)

    def expr(self,depth=0,allow_missing=False):
        start=self.i
        result=super().expr(depth,allow_missing)
        for at in range(start,self.i-1):
            kind,value,_=self.ts[at]
            if kind!="name" or value not in self.assert_array_bindings:
                continue
            previous=self.ts[at-1][1] if at else ""
            if previous==".":
                continue
            if self.ts[at+1][1] in base.ASSIGN|{"++","--"} or previous in {"++","--"}:
                self.assert_array_bindings.discard(value)
        return result

    def program(self):
        for i,(kind,v,_) in enumerate(self.ts[:-2]):
            if kind in {"name","string"} and v.strip(chr(34)+chr(39))=="length" and self.ts[i+1][1]==":":
                if not self.closed_length_at(i+2,{",","}"}):
                    raise Refusal("array_like_length_not_closed")
        self.asserts+=1
        count,tags=callback.Foundation.program(self)
        self.validate_this_observations()
        count-=1
        if not self.compare_calls:
            raise Refusal("no_compare_array_witness")
        if count<=0 and self.dynamic_asserts==0:
            raise Refusal("no_observable_assertion")
        if self.dynamic_asserts:
            if not self.callback_sites:
                raise Refusal("unreachable_callback_assertions")
            self.tags.add("callback-runtime-assertion-cardinality")
        return count,sorted(self.tags)


def classify(raw):
    if len(raw)>8150:
        raise Refusal("source_limit")
    try:
        fixture=raw.decode("utf-8")
        marker=base.META.search(fixture)
        metadata=base.yaml.safe_load(marker[1]) if marker else None
    except (UnicodeError,base.yaml.YAMLError):
        raise Refusal("bad_metadata")
    if not isinstance(metadata,dict):
        raise Refusal("bad_metadata")
    includes=metadata.get("includes") or []
    if includes!=["compareArray.js"]:
        raise Refusal("not_compare_array_include_only")
    flags=[v for v in (metadata.get("flags") or []) if v!="generated"]
    if flags not in ([],["noStrict"],["onlyStrict"]) or metadata.get("negative"):
        raise Refusal("unsupported_mode_or_negative")
    if re.search(r"""['"]use strict['"]""",fixture) or "__zig_test262_phase_start_v16" in fixture:
        raise Refusal("unsafe_directive_or_marker")
    count,tags=CompareArray(fixture,extra_asserts=True).program()
    modes=["strict"] if flags==["onlyStrict"] else ["non_strict"] if flags==["noStrict"] else ["non_strict","strict"]
    expected={"assertions":count} if "callback-runtime-assertion-cardinality" not in tags else {
        "assertions_min":max(1,count),"runtime_callback_assertions":True}
    return fixture,expected,modes,tags


def exact_helpers(repo):
    sources=[]
    for name,digest in HARNESS_SHA.items():
        raw=subprocess.check_output(["git","-C",str(repo),"show",base.PIN+":harness/"+name])
        if hashlib.sha256(raw).hexdigest()!=digest:
            raise ValueError("Pinned helper bytes changed: "+name)
        sources.append(raw.decode())
    return sources


def install_bridge(helpers):
    globals_=base.run_browser.__globals__
    old=globals_["JAVASCRIPT"]
    a=old.index('  Object.defineProperty(realm, "assert"')
    b=old.index('  realm.addEventListener("error"',a)
    exact=json.dumps(helpers,ensure_ascii=True).replace("<","\\u003c")
    added="""
  for (const text of HELPERS) {
    const setup = realm.document.createElement("script");
    setup.textContent = text;
    realm.document.body.append(setup);
  }
  const real = realm.assert;
  let assertDepth = 0;
  function observing(fn) {
    return (...args) => {
      const outer = assertDepth++ === 0;
      if (outer) assertions++;
      try { return fn(...args); }
      catch (e) { if (outer) assertionsFailed = true; throw e; }
      finally { assertDepth--; }
    };
  }
  const counted = Object.assign(observing(real), real);
  for (const key of ["sameValue", "notSameValue", "compareArray"]) {
    counted[key] = observing(real[key]);
  }
  realm.assert = counted;
  if (realm.assert !== counted || typeof realm.compareArray !== "function") {
    throw new Error("Pinned helper setup disagreed");
  }
""".replace("HELPERS",exact)
    globals_["JAVASCRIPT"]=old[:a]+added+old[b:]
    return globals_,old


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("repo","output","chromium","harness","prior-v41","prior-v42","prior-v43"):
        p.add_argument("--"+name,type=Path,required=name in {"repo","output"})
    p.add_argument("--inventory-only",action="store_true")
    a=p.parse_args()
    sites=base.inventory(a.repo)
    if len(sites)!=54126:
        raise ValueError("Wrong pinned inventory")
    subset=[(name,oid) for name,oid in sites if name.startswith("test/built-ins/Array/") and "_FIXTURE" not in name.rsplit("/",1)[-1]]
    totals=Counter(); reasons=Counter(); admitted={}; rows=[]
    for path,blob,raw in base.all_blobs(a.repo,subset):
        if raw is None:
            raise ValueError("Missing pinned original bytes")
        try:
            fixture,expected,modes,tags=classify(raw)
        except Refusal as exc:
            reasons[str(exc)]+=1
            continue
        group="/".join(path.split("/")[3:-1])
        totals[group]+=1
        admitted[path]={"sha256":hashlib.sha256(raw).hexdigest(),"blob":blob,"modes":modes,"tags":tags}
        for mode in modes:
            rows.append({"path":path,"id":f"{path}#{mode}","mode":mode,"source":fixture,"expectation":expected})
    report={"schema":1,"pin":base.PIN,"revision":base.PIN,"tracked":54126,"standalone":53832,"support":294,
            "array_inventory":len(subset),"admitted_files":len(admitted),"admitted_details":admitted,
            "enrolled_modes":len(rows),"admitted_groups":dict(totals),"refused":dict(reasons)}
    print(json.dumps({k:report[k] for k in ("admitted_files","enrolled_modes","admitted_groups","refused")}),flush=True)
    if not a.inventory_only:
        if any(getattr(a,n) is None for n in ("chromium","harness","prior_v41","prior_v42","prior_v43")):
            p.error("Paired replay requires the two engines and prior authenticated coverage")
        previous=callback.previous_union(a.prior_v41,a.prior_v42,a.prior_v43)
        exe,version,sha=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
        if sha!=base.CHROMIUM_SHA:
            raise ValueError("Wrong pinned Chromium")
        harness=a.harness.resolve(strict=True)
        base.verify_harness(str(harness))
        glob,old=install_bridge(exact_helpers(a.repo))
        smoke=[
            {"path":"positive-holes-nan","source":"assert.compareArray([,NaN,-0],[undefined,NaN,-0]); assert.sameValue(compareArray([1],[1]),true);",
             "expectation":{"assertions":2},"pass_expected":True},
            {"path":"negative-signed-zero","source":"assert.compareArray([0],[-0]);","expectation":{"assertions":1},"pass_expected":False},
        ]
        ctrl=[]
        for row in smoke:
            n,_=CompareArray(row["source"]).program()
            if n!=row["expectation"]["assertions"]:
                raise ValueError("Wrong authored count")
            for mode in ("strict","non_strict"):
                ctrl.append({**row,"mode":mode,"id":f"authored:{row['path']}#{mode}"})
        try:
            controls=list(callback.replay(exe,harness,ctrl))
            actual=list(callback.replay(exe,harness,rows))
        finally:
            glob["JAVASCRIPT"]=old
        for row in controls:
            n=row["zig_observed"]; ref=row["chromium_observed"]
            count=row["expectation"]["assertions"]
            ok=(row["zig"]==row["chromium"]=="match" if row["pass_expected"] else
                n and ref and n["assertion_failed"] and ref["assertion_failed"] and n["assertions"]==ref["assertions"]==count)
            if not ok:
                raise ValueError(f"Authored compareArray control failed: {row}")
        bypath=defaultdict(list)
        for row in actual:
            bypath[row["path"]].append(row)
        verified={name for name,rs in bypath.items() if sorted(r["mode"] for r in rs)==sorted(admitted[name]["modes"])
                  and all(r["zig"]==r["chromium"]=="match" for r in rs)}
        new=verified-previous
        report.update(browser={"version":version,"sha256":sha},native_sha256=hashlib.sha256(harness.read_bytes()).hexdigest(),
                      helper_sha256=HARNESS_SHA,authored_controls=controls,attempted_modes=len(actual),
                      counts=base.summary(actual),verified_all_required_modes=len(verified),verified_ids=sorted(verified),
                      new_ids=sorted(new),unique_new_verified=len(new),overlap_not_verified=sorted((set(admitted)&previous)-verified),
                      results=actual)
        print(json.dumps({k:report[k] for k in ("counts","verified_all_required_modes","unique_new_verified")}),flush=True)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")


if __name__=="__main__":
    main()
