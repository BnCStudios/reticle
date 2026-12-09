#!/usr/bin/env python3
"""Replay complete exact String built-in fixtures in the pinned closed-script lane."""
import argparse
from collections import Counter, defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import re

HERE=Path(__file__).resolve().parent
S=HERE.parent
def load(name,path):
    spec=importlib.util.spec_from_file_location(name,path)
    mod=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod
compare=load("v44_string_compare",S/"goal-v44/array-compare-v44.py")
baseline=load("v43_string_baseline",S/"goal-v43/string-cohort.py")
base=compare.base
Refusal=base.Refusal
METHODS={"split","replace","replaceAll","substr","toUpperCase","toLowerCase"} | {
    "at","charAt","charCodeAt","codePointAt","concat","endsWith","includes","indexOf","lastIndexOf",
    "padEnd","padStart","repeat","slice","substring","trim","trimStart","trimEnd","trimLeft","trimRight",
    "isWellFormed","toWellFormed",
}
FAMILIES=("test/built-ins/String/","test/annexB/built-ins/String/prototype/substr/","test/staging/sm/String/")


class ClosedString(compare.CompareArray):
    def __init__(self,source,allow_compare):
        super().__init__(source,negative=None,extra_asserts=True)
        self.allow_compare=allow_compare
        self.string_calls=0

    def note(self,method):
        self.string_calls+=1
        self.tags.add("string-"+method)

    def atom(self,depth,allow_missing=False):
        if [self.peek(i) for i in (0,1,2,3,5,6,7)] == ["String",".","prototype",".",".","call","("] and self.peek(4) in METHODS:
            self.note(self.peek(4))
            value="array-object" if self.peek(4)=="split" else "primitive"
            self.i+=7
            self.cost[self.scopes[-1]]+=1
            self.args_limited(depth,limit=8)
            return self.postfix(value,depth)
        if self.peek()=="String":
            consumed=1
            if self.peek(1)=="." and self.peek(2)=="prototype" and self.peek(3)=="." and self.peek(4) in METHODS|{"toString","valueOf"}:
                consumed=5
            elif self.peek(1)=="." and self.peek(2) in {"fromCodePoint","fromCharCode"}:
                consumed=3
            if self.peek(consumed)=="." and self.peek(consumed+1) in {"name","length"}:
                self.i+=consumed+2
                self.note("metadata")
                return self.postfix("primitive",depth)
            if allow_missing and self.peek(consumed) not in (".","(","["):
                self.i+=consumed
                self.note("metadata")
                return "function"
        if self.peek()=="compareArray" and not self.allow_compare:
            raise Refusal("compareArray without exact include")
        return super().atom(depth,allow_missing)

    def postfix(self,value,depth):
        while self.peek()=="." and self.peek(1) in METHODS and self.peek(2)=="(":
            if value=="function":
                raise Refusal("unsafe string receiver")
            method=self.peek(1)
            self.note(method)
            self.i+=2
            self.args_limited(depth,limit=8)
            value="array-object" if method=="split" else "primitive"
        return super().postfix(value,depth)

    def statement(self,top,depth):
        if top and self.peek()=="if" and not self.inductor:
            # Reuse the closed expression roles while requiring a single
            # unconditional top-level predicate and exact failure branch.
            self.i+=1
            self.need("(")
            self.expr()
            self.need(")")
            block=self.take("{")
            self.need("throw")
            if self.newline():raise Refusal("restricted throw")
            self.need("new")
            self.need("Test262Error")
            self.need("(")
            if not self.take(")"):
                self.expr()
                self.need(")")
            self.semicolon()
            if block:self.need("}")
            if self.peek()=="else":raise Refusal("not a closed failure predicate")
            self.tags.add("exact top-level failure guard")
            return
        return super().statement(top,depth)

    def program(self):
        self.asserts+=1
        n,_=compare.callback.Foundation.program(self)
        self.validate_this_observations()
        if not self.string_calls or self.dynamic_asserts:
            raise Refusal("unproved String or callback assertion count")
        if n==1 and "exact top-level failure guard" not in self.tags:
            raise Refusal("no observable check")
        return n-1,sorted(self.tags)


def classify(raw):
    if len(raw)>8150:raise Refusal("source limit")
    try:
        fixture=raw.decode()
        match=base.META.search(fixture)
        meta=base.yaml.safe_load(match[1]) if match else None
    except (UnicodeError,base.yaml.YAMLError) as e:
        raise Refusal("metadata") from e
    if not isinstance(meta,dict) or meta.get("negative"):raise Refusal("unsupported metadata")
    items=meta.get("includes") or []
    if items not in ([],["compareArray.js"]):raise Refusal("external harness")
    flags=meta.get("flags") or []
    if not isinstance(flags,list) or any(not isinstance(f,str) for f in flags):raise Refusal("metadata flags")
    flags=[f for f in flags if f!="generated"]
    if flags not in ([],["onlyStrict"],["noStrict"]):raise Refusal("unsupported mode")
    if re.search(r"""["']use strict["']""",fixture) or "__zig_test262_phase_start_v16" in fixture:
        raise Refusal("unproved prologue")
    n,tags=ClosedString(fixture,bool(items)).program()
    modes = ["strict"] if flags==["onlyStrict"] else ["non_strict"] if flags==["noStrict"] else ["non_strict","strict"]
    return fixture,{"assertions":n},modes,tags


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("repo","chromium","harness","output"):
        p.add_argument("--"+name,type=Path,required=True)
    a=p.parse_args()
    available=base.inventory(a.repo)
    if len(available)!=54126:raise ValueError("wrong pinned inventory")
    names=("goal-v41/test262-union.json","goal-v42/test262-progress.json","goal-v43/test262-progress.json","goal-v44/test262-progress.json")
    docs=[json.loads((S/name).read_bytes()) for name in names]
    prior={item for values in docs[0]["segments"].values() for item in values}|{item for d in docs[1:] for l in d["lanes"] for item in l["files"]}
    if len(prior)!=2434 or hashlib.sha256((S/names[-1]).read_bytes()).hexdigest()!="223e198d5b899fbefcfbbddb502dc1ea77b6cfdba5ce3f9c308aac5a20b4ad74":
        raise ValueError("prior union changed")
    selected=[(name,oid) for name,oid in available if name.startswith(FAMILIES) and not name.endswith("_FIXTURE.js")]
    tried, rows, rejects={},[],Counter()
    for name,oid,raw in base.all_blobs(a.repo,selected):
        if raw is None:raise ValueError("missing Git blob")
        if name in prior:continue
        try:source,expected,modes,tags=classify(raw)
        except Refusal as e:rejects[str(e)]+=1;continue
        tried[name]=dict(blob=oid,sha256=hashlib.sha256(raw).hexdigest(),modes=modes,tags=tags)
        rows.extend(dict(path=name,id=name+"#"+mode,mode=mode,source=source,expectation=expected) for mode in modes)
    print(f"Admitted {len(tried)}, mode pairs {len(rows)}; {rejects.most_common(7)}",flush=True)
    binary=a.harness.resolve(strict=True)
    exe,version,digest=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
    if digest!=base.CHROMIUM_SHA:raise ValueError("wrong Chromium binary")
    base.verify_harness(str(binary))
    glob,old=compare.install_bridge(compare.exact_helpers(a.repo))
    try:
        actual=list(compare.callback.replay(exe,binary,rows))
    finally:glob["JAVASCRIPT"]=old
    bypath=defaultdict(list)
    for r in actual:bypath[r["path"]].append(r)
    verified=sorted(name for name,rs in bypath.items() if sorted(r["mode"] for r in rs)==sorted(tried[name]["modes"]) and
                    all(r["zig"]==r["chromium"]=="match" for r in rs))
    report=dict(pin=base.PIN,browser={"version":version,"sha256":digest},native_sha256=hashlib.sha256(binary.read_bytes()).hexdigest(),
                standalone=53832, admitted_files=len(tried), attempted_modes=len(actual),verified_ids=verified,
                verified_all_required_modes=len(verified), admitted_details=tried, results=actual, refused=dict(rejects),
                scope="Whole-file exact pinned String positives, native scoped ordinary/primitive strings and pinned reference helpers, no regex or ambient code admission.")
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
    print(f"Verified {len(verified)} new exact files of {len(tried)} in {len(actual)} mode pairs.",flush=True)
if __name__=="__main__":main()
