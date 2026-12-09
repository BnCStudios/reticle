"""Exact pinned Test262 array/record slice; bounded literals and own data only."""
import argparse
from collections import Counter, defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = next(p for p in Path(__file__).resolve().parents
            if (p/"zig-browser-compliance-v5/standards/wide_js.py").is_file())
prior_script = next(p for p in (
    Path(__file__).with_name("test262-closed.py"),
    ROOT/"wide-conformance-v41/test262-closed.py",
    ROOT/"zig-browser-compliance-v5/standards/goal-v41/test262-closed.py",
) if p.is_file())
loader=importlib.util.spec_from_file_location("closed_v41_aggregate_dependencies",prior_script)
base=importlib.util.module_from_spec(loader)
loader.loader.exec_module(base)
Refusal=base.Refusal
AGGREGATE_TAGS={"array-literal","record-literal","array-isArray","object-hasOwn","property-in","property-delete"}
DANGEROUS = base.HOST | set("""__defineGetter__ __defineSetter__ __lookupGetter__
__lookupSetter__ caller callee valueOf toString toLocaleString hasOwnProperty
isPrototypeOf propertyIsEnumerable then catch bind call apply""".split())
SIMPLE_KEY=re.compile(r"[A-Za-z_$][A-Za-z_$0-9]*|(?:0|[1-9][0-9]{0,4})")
BINARY=base.BINARY | {"in"}

# Inject only literal index tokens. The older normalizer has no use of [].
SOURCE_LEX=base.LEX.pattern.replace(r"[+\-*/%<>&|^!~?:;(),.={}]",r"[+\-*/%<>&|^!~?:;(),.={}\[\]]")
if SOURCE_LEX==base.LEX.pattern:
    raise RuntimeError("failed to extend sealed lexer")
AGGREGATE_LEX=re.compile(SOURCE_LEX)


class Aggregates(base.Closed):
    """Closed ordinary records/arrays. No methods, coercion objects or prototypes."""
    def __init__(self, source, negative=None, extra_asserts=False):
        previous=base.LEX
        try:
            base.LEX=AGGREGATE_LEX
            super().__init__(source,negative,extra_asserts)
        finally:
            base.LEX=previous
        if self.functions:
            raise Refusal("aggregate_user_functions_outside_scope")
        self.terms=0

    def key(self, bracket=False):
        v=self.peek()
        if not v:
            raise Refusal("unsupported_key")
        kind=self.ts[self.i][0]
        k=v[1:-1] if kind=="string" else v
        if not SIMPLE_KEY.fullmatch(k) or k in DANGEROUS or (bracket and kind=="name"):
            raise Refusal("computed_or_prototype_key")
        if kind not in ("string","name","number"):
            raise Refusal("unsupported_key")
        self.i+=1
        return k

    def postfix(self, value, depth):
        while True:
            if self.take("."):
                if value=="function" or self.i==len(self.ts) or self.ts[self.i][0]!="name":
                    raise Refusal("unapproved_dot_member")
                self.key()
                self.tags.add("ordinary-property")
                value="property"
            elif self.take("["):
                if value=="function":raise Refusal("function_value_not_closed")
                self.key(True)
                self.need("]")
                self.tags.add("ordinary-property")
                value="property"
            else:
                break
        if self.peek()=="(":
            # Includes arbitrary method invocation through aliases/prototypes.
            raise Refusal("unapproved_member_call")
        if self.peek() in ("++","--") and not self.newline():
            if value!="reference":raise Refusal("unsafe_update_target")
            if self.inductor is not None and self.peek(-1) in (self.inductor,")"):
                raise Refusal("loop_index_write")
            self.i+=1
            self.tags.add("assignment-update")
            value="primitive"
        return value

    def atom(self, depth, allow_missing=False):
        if depth>28:raise Refusal("expression_depth")
        value=self.peek()
        if value in ("[","{"):
            self.cost[self.scopes[-1]]+=1
            self.i+=1
            n=0
            end="]" if value=="[" else "}"
            while not self.take(end):
                n+=1
                self.terms+=1
                if n>32 or self.terms>192:raise Refusal("aggregate_literal_capacity")
                if value=="[" and self.take(","):
                    self.tags.add("array-hole")
                    continue
                if value=="{":
                    self.key()
                    self.need(":")
                self.expr(depth+1)
                if self.take(end):break
                self.need(",")
            self.tags.add("array-literal" if value=="[" else "record-literal")
            return self.postfix("aggregate",depth)
        builtin=(value,self.peek(1),self.peek(2))
        if builtin in (("Array",".","isArray"),("Object",".","hasOwn")):
            self.cost[self.scopes[-1]]+=1
            self.i+=3
            self.need("(")
            self.expr(depth+1)
            if value=="Object":
                self.need(",")
                self.key(True)
            self.need(")")
            self.tags.add("array-isArray" if value=="Array" else "object-hasOwn")
            return self.postfix("primitive",depth)
        # Native object reads only; no speculative unresolved globals.
        if value=="typeof" and self.peek(1) not in base.VALUES and self.peek(1) not in ("[","{","(", '"', "'"):
            at=self.i+1
            if at<len(self.ts) and self.ts[at][0]=="name" and not self.bound(self.peek(1)):
                raise Refusal("aggregate_unbound_typeof")
        return super().atom(depth,allow_missing)

    def expr(self, depth=0, allow_missing=False):
        first=self.peek()
        origin=self.i
        base_value=self.atom(depth,allow_missing)
        if self.peek() in base.ASSIGN:
            if base_value not in ("reference","property"):
                raise Refusal("unsafe_assignment_target")
            if base_value=="property" and (not self.bound(first) or self.ts[origin][0]!="name" or self.inductor is not None):
                raise Refusal("unproved_property_write_root")
            if self.inductor is not None and first in (self.inductor,"("):
                raise Refusal("loop_index_write")
            self.i+=1
            self.tags.add("property-write" if base_value=="property" else "assignment-update")
            self.expr(depth+1)
            return "primitive"
        while self.peek() in BINARY:
            op=self.peek()
            self.i+=1
            if base_value=="function" or self.atom(depth)=="function":
                raise Refusal("function_value_not_closed")
            if op=="in":self.tags.add("property-in")
            base_value="primitive"
        if self.take("?"):
            self.expr(depth+1)
            self.need(":")
            self.expr(depth+1)
            return "primitive"
        return base_value

    def program(self):
        asserts,tags=super().program()
        if not (AGGREGATE_TAGS & self.tags):
            raise Refusal("no_aggregate_witness")
        return asserts,tags


class Deletes(Aggregates):
    def atom(self, depth, allow_missing=False):
        if not self.take("delete"):
            return super().atom(depth,allow_missing)
        if depth>28:raise Refusal("expression_depth")
        self.cost[self.scopes[-1]]+=1
        parens=self.take("(")
        root=self.name()
        if not self.bound(root):raise Refusal("unproved_property_delete_root")
        if self.postfix("reference",depth)!="property":raise Refusal("unproved_property_delete_target")
        if parens:self.need(")")
        self.tags.add("property-delete")
        return "primitive"

    def program(self):
        result=super().program()
        if "property-delete" not in self.tags:raise Refusal("no_delete_witness")
        return result


def classify(raw, deletes=False):
    klass=base.Closed
    try:
        base.Closed=Deletes if deletes else Aggregates
        source,expectation,modes,tags=base.classify(raw,extra_asserts=True)
    finally:
        base.Closed=klass
    if not isinstance(expectation,dict):
        raise Refusal("aggregate_negatives_outside_scope")
    return source,expectation,modes,tags


def prior_ids(paths):
    traces={}
    expected={"frozen":399,"functions":34,"closed":722,"exceptions":20,"pin_migration":117,"string_units":10}
    for k,p in paths.items():
        report=json.loads(p.read_bytes())
        revision=report.get("revision",report.get("test262_revision"))
        if revision!=base.PIN:raise ValueError("wrong sealed pin for "+k)
        if k=="frozen":
            found={x["path"] for x in report["eligible_cases"] if x["zig"]==x["chromium"]=="match"}
        elif k=="closed":
            found=set(report["verified_ids"])
        elif k in ("functions","exceptions"):
            found={x.get("case",x.get("upstream_path")) for x in report["cases"] if x["status"]=="pass"}
        else:
            field={"pin_migration":"verified","string_units":"pass"}[k]
            found={x["path"] for x in report["files"] if x[field]}
        if None in found or len(found)!=expected[k]:raise ValueError("wrong sealed count or shape for "+k)
        traces[k]=found
    prior=set().union(*traces.values())
    if len(prior)!=838:raise ValueError("wrong 838-ID union")
    return prior


def replay(exe,harness,enrolled):
    for i in range(0,len(enrolled),90):
        current=enrolled[i:i+90]
        try:browser=base.run_browser(exe,current)
        except (ValueError,RuntimeError,OSError,subprocess.SubprocessError):
            browser=[None]*len(current)
        for row,ref in zip(current,browser,strict=True):
            try:native=base.run_native(harness,row)
            except (ValueError,RuntimeError,OSError,subprocess.SubprocessError):native=None
            yield dict({k:v for k,v in row.items() if k!="source"},
                zig=base.status(native,row["expectation"],True) if native else "error",
                chromium=base.status(ref,row["expectation"],False) if ref else "error",
                zig_observed=native,chromium_observed=ref)


AUTHORED = {
    "sparse-slots-vs-undefined": ("var a=[1,,undefined,]; assert.sameValue(a.length,3); assert.sameValue(a[1],undefined); assert.sameValue(1 in a,false); assert.sameValue(2 in a,true);", 4),
    "record-duplicates-and-identity": ("var a={x:1,'x':2,0:'zero'}; var alias=a; assert(a===alias); assert(a!=={x:2,0:'zero'}); assert.sameValue(alias.x,2); assert.sameValue(a[0],'zero');", 4),
    "nested-alias-mutation-and-keys": ("var root={payload:[{x:1}]}; var alias=root.payload[0]; alias.x += 7; assert.sameValue(root.payload[0].x,8); assert.sameValue(Object.hasOwn(root.payload[0],'x'),true); assert.sameValue(Object.hasOwn(root.payload[0],'y'),false);", 3),
    "array-brand-vs-record": ("assert.sameValue(Array.isArray([]),true); assert.sameValue(Array.isArray({length:0}),false); assert.sameValue(typeof [],'object'); assert.sameValue(typeof {},'object');", 4),
    "growth-and-truncate": ("var a=[1,2]; a[4]=5; assert.sameValue(a.length,5); assert.sameValue(3 in a,false); a.length=1; assert.sameValue(a.length,1); assert.sameValue(4 in a,false);", 4),
    "rhs-sees-assignment-target-before-alias-rebind": ("var a={x:10}; var first=a; var second={x:20}; a.x += (a=second).x; assert.sameValue(first.x,30); assert.sameValue(second.x,20); assert(a===second);", 3),
}


DELETE_AUTHORED = {
    "deleting-an-index-makes-a-hole": ("var a=[7,8]; assert.sameValue(delete a[0],true); assert.sameValue(a.length,2); assert.sameValue(0 in a,false);", 3),
    "own-record-delete-visible-through-alias": ("var a={x:2}; var q=a; assert.sameValue(delete (q.x),true); assert.sameValue(Object.hasOwn(a,'x'),false); assert.sameValue(delete q.x,true);",3),
}


def authored_rows(deletes=False):
    for name,(source,count) in (DELETE_AUTHORED if deletes else AUTHORED).items():
        n,_=(Deletes if deletes else Aggregates)(source,extra_asserts=True).program()
        if n!=count:raise ValueError("authored assertion count mismatch")
        for mode in ("strict","non_strict"):
            yield dict(path=name,id=f"authored:{name}#{mode}",mode=mode,source=source,expectation={"assertions":count})


def main():
    p=argparse.ArgumentParser(description=__doc__)
    keys=("frozen","functions","closed","exceptions","pin_migration","string_units")
    for key in (*keys,"repo","output"):
        p.add_argument("--"+key.replace("_","-"),required=key in ("repo","output"),type=Path)
    for key in ("harness","chromium"):
        p.add_argument("--"+key,type=Path)
    p.add_argument("--inventory-only",action="store_true")
    p.add_argument("--deletes-only",action="store_true",help="Enroll only special bounded positive delete cases")
    p.add_argument("--sealed-inventory",type=Path,help="Replay an earlier exhaustive census; recheck every enrolled source and shape")
    a=p.parse_args()
    if not a.inventory_only and any(getattr(a,k) is None for k in (*keys,"harness","chromium")):
        p.error("sealed lane reports plus two engines required for execution")
    if not a.inventory_only:
        paths={k:getattr(a,k) for k in keys}
        prior=prior_ids(paths)
        exe,version,sha=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
        if sha!=base.CHROMIUM_SHA:raise ValueError("unpinned Chromium binary")
        harness=a.harness.resolve()
        base.verify_harness(str(harness))
    choices=base.inventory(a.repo)
    if len(choices)!=54126:raise ValueError("wrong inventory")
    sealed=None
    selected=choices
    if a.sealed_inventory:
        sealed=json.loads(a.sealed_inventory.read_bytes())
        if sealed["pin"]!=base.PIN or sealed["tracked"]!=len(choices) or sealed["attempted_modes"]!=0 or bool(sealed.get("deletes_only"))!=a.deletes_only:
            raise ValueError("invalid earlier enrollment census")
        wanted=sealed["admitted_details"]
        selected=[(k,oid) for k,oid in choices if k in wanted]
        if len(wanted)!=len(selected) or any(oid!=wanted[k]["blob"] for k,oid in selected):
            raise ValueError("earlier enrollment disagrees with pinned source")
    refused=Counter(sealed["refused"]) if sealed else Counter()
    enrolled=[]
    designs={}
    for path,oid,raw in base.all_blobs(a.repo,selected):
        if raw is None:raise ValueError("missing pinned source")
        if "_FIXTURE" in path.rsplit("/",1)[-1]:continue
        try: source,expect,modes,tags=classify(raw,a.deletes_only)
        except Refusal as e:refused[str(e)]+=1;continue
        designs[path]=dict(sha256=hashlib.sha256(raw).hexdigest(),blob=oid,modes=modes,tags=tags)
        for mode in modes:
            enrolled.append(dict(path=path,id=f"{path}#{mode}",mode=mode,source=source,expectation=expect))
    if sealed and (designs!=sealed["admitted_details"] or len(enrolled)!=sealed["enrolled_modes"]):
        raise ValueError("enrollment changed on replay")
    out=dict(scope="Exact pinned full-source enrollment, script-only, bounded aggregate literals and literal own-property access; no callbacks/prototype mutation. Both required modes; negative scripts excluded from this new lane.",
             deletes_only=a.deletes_only,pin=base.PIN,tracked=54126,standalone=53832,support=294,admitted_files=len(designs),attempted_modes=0,
             enrolled_modes=len(enrolled),admitted_details=designs,refused=dict(refused),
             sealed_inventory_sha256=hashlib.sha256(a.sealed_inventory.read_bytes()).hexdigest() if sealed else None)
    print(json.dumps({k:out[k] for k in ("admitted_files","enrolled_modes","refused")}),flush=True)
    if not a.inventory_only:
        authored=list(replay(exe,harness,list(authored_rows(a.deletes_only))))
        actual=list(replay(exe,harness,enrolled))
        bypath=defaultdict(list)
        for row in actual:bypath[row["path"]].append(row)
        good={k for k,rs in bypath.items() if len(rs)==len(designs[k]["modes"]) and all(r["zig"]==r["chromium"]=="match" for r in rs)}
        overlap=set(bypath)&prior
        new=good-prior
        out.update(attempted_modes=len(actual),browser=dict(version=version,sha256=sha),
                   native_sha256=hashlib.sha256(harness.read_bytes()).hexdigest(),
                   previous_checkpoint_sha={k:hashlib.sha256(v.read_bytes()).hexdigest() for k,v in paths.items()},
                   counts=base.summary(actual),verified_all_required_modes=len(good),verified_ids=sorted(good),
                   prior_unique_ids=len(prior),overlap_verified=sorted(overlap&good),
                   overlap_not_verified=sorted(overlap-good),unique_new_verified=len(new),new_ids=sorted(new),
                   combined_unique_lower_bound=len(prior|good),target_50_percent=26916,
                   authored_controls=authored,authored_matches=base.summary(authored),
                   results=actual)
    a.output.write_text(json.dumps(out,indent=2,sort_keys=True)+"\n")
    if not a.inventory_only:
        print(json.dumps({k:out[k] for k in ("counts","verified_all_required_modes","unique_new_verified","new_ids","overlap_not_verified","combined_unique_lower_bound")},indent=2))


if __name__=="__main__":
    main()
