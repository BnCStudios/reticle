"""Exact complete Test262 Sputnik checks: primitive predicates with Test262Error failure."""
import argparse
from collections import Counter, defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess

ROOT=next(p for p in Path(__file__).resolve().parents if (p/"zig-browser-compliance-v5/standards/wide_js.py").is_file())
dependency=next(p for p in (ROOT/"wide-conformance-v41/test262-closed.py",ROOT/"zig-browser-compliance-v5/standards/goal-v41/test262-closed.py") if p.is_file())
spec=importlib.util.spec_from_file_location("primitive_closed_v41",dependency)
base=importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)
modes_bridge=base.run_browser.__globals__
Refusal=base.Refusal
STA_SHA="1930c54af79455c484799f43e9a28e2b2f15c40d0917c9941ca54e26db243f35"


class Legacy(base.Closed):
    """Do not evaluate arbitrary source; every token is consumed by the closed grammar."""
    allow_direct_helpers=False
    allow_callable_guards=False

    def __init__(self, source, negative=None, extra_asserts=True):
        super().__init__(source,negative,extra_asserts)
        self.guards=0
        self.guard_scopes=set()
        if self.functions and not self.allow_direct_helpers:raise Refusal("legacy_helper_scope")
        if "Test262Error" in self.functions:raise Refusal("protected_Test262Error_binding")

    def declare_name(self, *, parameter=False):
        if self.peek()=="Test262Error":raise Refusal("protected_Test262Error_binding")
        return super().declare_name(parameter=parameter)

    def statement(self, top, depth):
        if self.peek()=="throw":
            if not self.control_depth or (len(self.scopes)!=1 and not self.allow_callable_guards) or self.negative:
                raise Refusal("unguarded_legacy_failure")
            self.i+=1
            if self.newline():raise Refusal("legacy_throw_line_break")
            self.need("new")
            self.need("Test262Error")
            self.need("(")
            if not self.take(")"):
                self.expr(depth+1)
                self.need(")")
            self.semicolon()
            self.guards+=1
            self.guard_scopes.add(self.scopes[-1])
            return
        return super().statement(top,depth)

    def program(self):
        # Base requires at least one observable assertion. Our conditional
        # failure statements are real assertions: never count them as host
        # calls, because in a passing test their failure arms don't execute.
        self.asserts+=1
        count,tags=super().program()
        if not self.guards:raise Refusal("no_legacy_predicate")
        if self.allow_callable_guards:
            active={""}
            pending=[""]
            while pending:
                for f in self.edges[pending.pop()]:
                    if f not in active:
                        active.add(f)
                        pending.append(f)
            if not self.guard_scopes <= active:
                raise Refusal("unreachable_callable_guard")
        self.tags.add("legacy-guarded-Test262Error")
        return count-1,sorted(self.tags)


class WithHelpers(Legacy):
    allow_direct_helpers=True


class WithCallableGuards(WithHelpers):
    allow_callable_guards=True


def classify(raw, direct_helpers=False, callable_guards=False):
    if b"Test262Error" not in raw:raise Refusal("no_legacy_constructor")
    klass=base.Closed
    try:
        base.Closed=WithCallableGuards if callable_guards else (WithHelpers if direct_helpers else Legacy)
        source,expectation,modes,tags=base.classify(raw,extra_asserts=True)
    finally:base.Closed=klass
    if not isinstance(expectation,dict):raise Refusal("legacy_negative")
    return source,expectation,modes,tags


def sta(repo):
    p=subprocess.run(["git","-C",str(repo),"show",base.PIN+":harness/sta.js"],capture_output=True,check=True)
    if hashlib.sha256(p.stdout).hexdigest()!=STA_SHA:raise ValueError("pinned Test262 sta.js bytes differ")
    return p.stdout.decode()


def browser(exe,cases,helper):
    # Same isolated script realms and original fixture source as v41. The
    # separate setup script is byte-identical upstream sta.js, not a fixture edit.
    literal=json.dumps(helper,ensure_ascii=True).replace("<","\\u003c")
    js=modes_bridge["JAVASCRIPT"]
    old='Object.defineProperty(realm, "$DONOTEVALUATE", {value: () => { throw new realm.Error("Unexpected evaluation"); }});'
    new='const setup=realm.document.createElement("script"); setup.textContent='+literal+'; realm.document.body.append(setup);'
    if old not in js:raise ValueError("reference bridge changed")
    modes_bridge["JAVASCRIPT"]=js.replace(old,new).replace(
        'event.error?.name || "UnclassifiedError"',
        '(event.error instanceof realm.Test262Error) ? "Test262Error" : (event.error?.name || "UnclassifiedError")')
    try:return base.run_browser(exe,cases)
    finally:modes_bridge["JAVASCRIPT"]=js


def controls(exe,harness,helper):
    accepted='var v=6; if (v * 7 !== 42) { throw new Test262Error("failed skip"); }'
    rejected='var v=6; if (v * 7 !== 41) { throw new Test262Error("must run"); }'
    rows=[]
    for mode in ("non_strict","strict"):
        for passes,source in ((True,accepted),(False,rejected)):
            count,_=Legacy(source).program()
            if count!=0:raise ValueError("fake host count in legacy control")
            rows.append(dict(id=f"authored-{mode}-passes={passes}",mode=mode,source=source,expect_pass=passes))
    checks=[]
    for item,ref in zip(rows,browser(exe,rows,helper),strict=True):
        zig=base.run_native(harness,item)
        passes=item["expect_pass"]
        if not (ref["entered"] and ref["assertions"]==zig["assertions"]==0 and
                (ref["error"],ref["phase"])==((None,None) if passes else ("Test262Error","runtime")) and
                (zig["error_name"],zig["phase"])==((None,None) if passes else ("ScriptThrow","runtime"))):
            raise ValueError("Test262Error branch control did not execute as expected: "+repr((item,ref,zig)))
        checks.append(dict(id=item["id"],native=zig,chromium=ref))
    return checks


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("repo","output"):p.add_argument("--"+name,type=Path,required=True)
    for name in ("harness","chromium","sealed-inventory"):p.add_argument("--"+name,type=Path)
    p.add_argument("--inventory-only",action="store_true")
    p.add_argument("--direct-helpers",action="store_true")
    p.add_argument("--callable-guards",action="store_true")
    p.add_argument("--prior-ids",type=Path,help="JSON array, optional sealed baseline for dedup")
    a=p.parse_args()
    h=[]
    if not a.inventory_only:
        if not a.harness or not a.chromium:p.error("both engines required")
        exe,version,sha=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
        if sha!=base.CHROMIUM_SHA:raise ValueError("wrong Chromium pin")
        harness=a.harness.resolve()
        base.verify_harness(str(harness))
        helper=sta(a.repo)
        h=controls(exe,harness,helper)
    choices=base.inventory(a.repo)
    if len(choices)!=54126:raise ValueError("wrong Test262 inventory")
    previous=json.loads(a.sealed_inventory.read_bytes()) if a.sealed_inventory else None
    refused=Counter(previous["refused"] if previous else {})
    if previous:
        if previous["pin"]!=base.PIN or previous["tracked"]!=54126 or previous["attempted_modes"]!=0 or bool(previous.get("direct_helpers"))!=a.direct_helpers or bool(previous.get("callable_guards"))!=a.callable_guards:
            raise ValueError("wrong sealed inventory")
        roster=previous["admitted_details"]
        choices=[(path,oid) for path,oid in choices if path in roster]
        if len(choices)!=len(roster) or any(roster[path]["blob"]!=oid for path,oid in choices):
            raise ValueError("sealed roster differs from pin")
    designs={}
    enrolled=[]
    for path,oid,raw in base.all_blobs(a.repo,choices):
        if raw is None:raise ValueError("missing pinned source")
        if "_FIXTURE" in path.rsplit("/",1)[-1]:continue
        try:source,expect,modes,tags=classify(raw,a.direct_helpers,a.callable_guards)
        except Refusal as e:refused[str(e)]+=1;continue
        designs[path]=dict(sha256=hashlib.sha256(raw).hexdigest(),blob=oid,modes=modes,tags=tags)
        enrolled.extend(dict(path=path,id=f"{path}#{mode}",mode=mode,source=source,expectation=expect) for mode in modes)
    if previous and (designs!=previous["admitted_details"] or len(enrolled)!=previous["enrolled_modes"]):
        raise ValueError("sealed enrollment changed on replay")
    report=dict(pin=base.PIN,tracked=54126,standalone=53832,classified_profile="Primitive guarded legacy Test262Error, exact unmodified complete upstream bodies, all required classic modes",
                direct_helpers=a.direct_helpers,callable_guards=a.callable_guards,admitted_files=len(designs),admitted_details=designs,enrolled_modes=len(enrolled),attempted_modes=0,refused=dict(refused),controls=h)
    print(json.dumps({k:report[k] for k in ("admitted_files","enrolled_modes","refused")}),flush=True)
    if not a.inventory_only:
        actual=[]
        for i in range(0,len(enrolled),90):
            current=enrolled[i:i+90]
            for row,ref in zip(current,browser(exe,current,helper),strict=True):
                zig=base.run_native(harness,row)
                actual.append(dict({k:v for k,v in row.items() if k!="source"},
                    zig=base.status(zig,row["expectation"],True),
                    chromium=base.status(ref,row["expectation"],False) if ref["entered"] else "not_executed",
                    zig_observed=zig,chromium_observed=ref))
        completed=defaultdict(list)
        for row in actual:completed[row["path"]].append(row)
        good={k for k,rs in completed.items() if len(rs)==len(designs[k]["modes"]) and all(r["zig"]==r["chromium"]=="match" for r in rs)}
        prior=set(json.loads(a.prior_ids.read_bytes())) if a.prior_ids else None
        report.update(attempted_modes=len(actual),verified_all_required_modes=len(good),verified_ids=sorted(good),
                      unique_new_verified=len(good-prior) if prior is not None else None,
                      new_ids=sorted(good-prior) if prior is not None else None,
                      counts=base.summary(actual), results=actual, browser=dict(version=version,sha256=sha),
                      official_setup_sha256=STA_SHA, native_sha256=hashlib.sha256(harness.read_bytes()).hexdigest())
        print(json.dumps({k:report[k] for k in ("verified_all_required_modes","unique_new_verified","counts")}),flush=True)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")


if __name__=="__main__":main()
