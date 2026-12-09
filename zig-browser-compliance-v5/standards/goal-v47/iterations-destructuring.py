"""Pinned Test262 bounded declarative destructuring: original source only."""
import argparse
from collections import Counter, defaultdict
import importlib.util
import json
from pathlib import Path
import re
import yaml
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("iter_sealed_substrate",HERE/"iterations-replay.py")
substrate=importlib.util.module_from_spec(spec);spec.loader.exec_module(substrate)
base=substrate.base
cmp=substrate.cmp
Refusal=base.Refusal
RANGES=tuple("test/language/"+x+"/" for x in ("statements/variable","statements/let","statements/const",
    "expressions/assignment","statements/for-in","statements/for-of","statements/for",
    "statements/function","expressions/function","expressions/arrow-function"))
META_DSTR={"destructuring-binding","destructuring-assignment","object-rest"}


class Destructure(substrate.IterableIterations):
    def __init__(self,src,includes):
        super().__init__(src)
        self.includes=includes
        self.pattern_sites=0
        self.pattern_elements=0
        self.throws_shape=False
        if "compareArray" in self.functions:raise Refusal("descriptor_helper_shadow")

    def declare_name(self,*,parameter=False):
        if self.peek()=="compareArray":raise Refusal("descriptor_helper_shadow")
        return super().declare_name(parameter=parameter)

    def match_end(self):
        depth=[]
        for i,(_,v,_) in enumerate(self.ts[self.i:],self.i):
            if v in ("[","{","("):depth.append({"[":"]","{":"}","(":")"}[v])
            elif v in ("]","}",")"):
                if not depth or depth.pop()!=v:return None
                if not depth:return i+1
        return None

    def rest(self):
        if tuple(self.peek(i) for i in range(3))!=(".",".","."):return False
        self.i+=3
        self.tags.add("sealed-destructuring-rest")
        return True

    def binding(self,kind):
        n=self.peek()
        if self.i>=len(self.ts) or self.ts[self.i][0]!="name":raise Refusal("unsupported_destructuring_target")
        if kind=="assign":
            self.i+=1
            if not self.bound(n) or n in self.induction_bounds or n in base.PROTECTED:
                raise Refusal("destructuring_target_not_closed")
        else:
            self.declare_name()
            if kind=="var" and len(self.scopes)==1:self.locals[0].add(n)
        self.pattern_elements+=1
        if self.pattern_elements>96:raise Refusal("destructuring_pattern_size")

    def pattern(self,kind,depth=0):
        if depth>6:raise Refusal("destructuring_pattern_depth")
        self.pattern_sites+=1
        self.tags.add("sealed-destructuring-"+kind)
        if self.take("["):
            seen=0
            while not self.take("]"):
                seen+=1
                if seen>32:raise Refusal("destructuring_array_pattern_size")
                if self.take(","):continue
                is_rest=self.rest()
                if self.peek() in ("[","{"):self.pattern(kind,depth+1)
                else:self.binding(kind)
                if is_rest:
                    self.need("]");break
                if self.take("="):
                    self.expr(depth+1)
                    self.tags.add("sealed-destructuring-default")
                if self.take("]"):break
                self.need(",")
            return
        self.need("{")
        seen=0
        while not self.take("}"):
            seen+=1
            if seen>32:raise Refusal("destructuring_object_pattern_size")
            if self.rest():
                self.binding(kind);self.need("}");break
            if self.take("["):
                self.key(True);self.need("]");self.need(":")
                if self.peek() in ("[","{"):self.pattern(kind,depth+1)
                else:self.binding(kind)
            elif self.peek(1)==":":
                if self.i>=len(self.ts):raise Refusal("missing_destructuring_property")
                if self.ts[self.i][0]=="name":self.key(False)
                else:self.key(True)
                self.need(":")
                if self.peek() in ("[","{"):self.pattern(kind,depth+1)
                else:self.binding(kind)
            else:self.binding(kind)
            if self.take("="):
                self.expr(depth+1)
                self.tags.add("sealed-destructuring-default")
            if self.take("}"):break
            self.need(",")

    def has_pattern_declarator(self):
        # Find the first token of each top-level comma-separated declarator,
        # not array/object literal syntax in an ordinary initializer.
        j=self.i+1
        depth=[]
        head=True
        while j<len(self.ts):
            _,t,newline=self.ts[j]
            if not depth and (t in (";","}") or newline and not head and t in {"var","let","const","assert"}):break
            if head and not depth and t in ("[","{"):return True
            if t in ("[","{","("):depth.append({"[":"]","{":"}","(":")"}[t])
            elif t in ("]","}",")"):
                if not depth or depth.pop()!=t:break
            head=not depth and t==","
            j+=1
        return False

    def statement(self,top,depth):
        if self.peek() in ("var","let","const") and self.has_pattern_declarator():
            if depth>24:raise Refusal("statement_depth")
            kind=self.peek();self.i+=1
            self.cost[self.scopes[-1]]+=1
            while True:
                if self.peek() in ("[","{"):
                    self.pattern(kind)
                    self.need("=");self.expr(depth+1)
                else:
                    self.binding(kind)
                    if self.take("="):self.expr(depth+1)
                    elif kind=="const":raise Refusal("const_initializer")
                if not self.take(","):break
            self.semicolon();return
        if tuple(self.peek(i) for i in range(3))==("assert",".","compareArray"):
            self.i+=3;self.args(depth+1)
            self.asserts+=1;self.dynamic_checks+=1
            self.semicolon();return
        if tuple(self.peek(i) for i in range(3))==("assert",".","throws") and top and not self.throws_shape:
            self.i+=3;self.need("(")
            if self.name() not in {"TypeError","ReferenceError"}:raise Refusal("destructuring_exception_class")
            self.need(",")
            fn=self.take("function")
            self.need("(");self.need(")")
            if not fn:self.need("=>")
            self.need("{")
            self.locals.append(set())
            before=self.pattern_sites
            self.throws_shape=True
            self.statement(False,depth+1)
            self.throws_shape=False
            if self.pattern_sites<=before:raise Refusal("exception_thunk_lacks_destructuring")
            self.locals.pop()
            self.need("}");self.need(")")
            self.asserts+=1;self.dynamic_checks+=1;self.semicolon();return
        return super().statement(top,depth)

    def expr(self,depth=0,allow_missing=False):
        if depth>28:raise Refusal("expression_depth")
        if self.peek() in ("[","{"):
            end=self.match_end()
            if end is not None and end<len(self.ts) and self.ts[end][1]=="=":
                self.pattern("assign")
                if self.i!=end:raise Refusal("destructuring_assignment_span_changed")
                self.need("=");self.expr(depth+1)
                return "primitive"
        return super().expr(depth,allow_missing)

    def atom(self,depth,allow_missing=False):
        if self.peek()=="compareArray" and "compareArray.js" in self.includes:
            self.i+=1;self.args(depth+1);return "primitive"
        if self.peek()=="Object" and self.peek(1)=="." and self.peek(2) in ("keys","hasOwn"):
            self.i+=3;self.args(depth+1);return self.postfix("primitive",depth)
        return super().atom(depth,allow_missing)

    def counted_for(self,depth):
        if self.peek(1) in ("let","const","var") and self.peek(2) in ("[","{"):
            if self.iterable_depth or len(self.scopes)!=1:raise Refusal("nested_destructuring_iteration")
            self.need("(")
            kind=self.peek();self.i+=1
            self.locals.append(set())
            self.pattern(kind)
            operator=self.peek()
            if operator not in ("in","of"):raise Refusal("destructuring_loop_head_outside_scope")
            self.i+=1
            self.iterable_source(operator);self.need(")")
            previous=self.inductor;self.inductor="$sealed_iterable"
            self.iterable_depth+=1
            self.statement(False,depth+1)
            self.iterable_depth-=1;self.inductor=previous
            self.locals.pop()
            self.tags.add("sealed-destructuring-for-"+operator)
        else:super().counted_for(depth)

    def program(self):
        count,tags=super().program()
        if not self.pattern_sites:raise Refusal("no_destructuring_witness")
        return count,tags


def classify(raw):
    if len(raw)>8150:raise Refusal("source_limit")
    try:
        src=raw.decode()
        m=base.META.search(src)
        if m is None:raise Refusal("metadata_missing")
        md=yaml.safe_load(m[1])
    except (yaml.YAMLError,UnicodeError):raise Refusal("metadata_invalid")
    if not isinstance(md,dict) or md.get("negative"):raise Refusal("positive_classic_only")
    if not META_DSTR.intersection(md.get("features") or ()) and not re.search(r"\b(?:const|let|var)\s*[\[{]",src):
        raise Refusal("no_destructuring_candidate")
    flags=md.get("flags") or []
    if not isinstance(flags,list) or len(set(flags))!=len(flags):raise Refusal("metadata_invalid")
    flags=[x for x in flags if x!="generated"]
    if flags not in ([],["noStrict"],["onlyStrict"]):raise Refusal("special_execution_mode")
    includes=md.get("includes") or []
    if includes not in ([],["compareArray.js"]):raise Refusal("external_fixture_helpers")
    if "__zig_test262_phase_start_v16" in src:raise Refusal("phase_marker_outside_harness")
    n,tags=Destructure(src,includes).program()
    modes=["strict"] if flags==["onlyStrict"] else (["non_strict"] if flags==["noStrict"] else ["non_strict","strict"])
    return src,n,modes,tags


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("repo","output","prior-ids","chromium","harness","sealed-inventory"):
        p.add_argument("--"+k,type=Path,required=k in ("repo","output"))
    p.add_argument("--inventory-only",action="store_true")
    p.add_argument("--whole-language",action="store_true")
    a=p.parse_args()
    universe=base.inventory(a.repo)
    if len(universe)!=54126:raise ValueError("wrong fixed inventory")
    scope=("test/language/","test/built-ins/") if a.whole_language else RANGES
    chosen=[(p,blob) for p,blob in universe if p.startswith(scope) and "_FIXTURE" not in p.rsplit("/",1)[1]]
    count=len(chosen)
    frozen=json.loads(a.sealed_inventory.read_bytes()) if a.sealed_inventory else None
    if frozen:
        if frozen["pin"]!=base.PIN or frozen["attempted_modes"]!=0 or count!=frozen["candidate_paths"] or bool(frozen.get("whole_language"))!=a.whole_language:
            raise ValueError("wrong sealed destructuring roster")
        known=frozen["admitted_details"]
        chosen=[(p,blob) for p,blob in chosen if p in known]
        if len(chosen)!=len(known) or any(blob!=known[p]["blob"] for p,blob in chosen):raise ValueError("changed pinned roster")
    refusal=Counter(frozen["refused"] if frozen else {})
    details,rows={},[]
    for p,blob,raw in base.all_blobs(a.repo,chosen):
        if raw is None:raise ValueError("missing pinned source")
        try:src,n,modes,tags=classify(raw)
        except Refusal as e:refusal[str(e)]+=1;continue
        details[p]=dict(blob=blob,sha256=substrate.digest(raw),modes=modes,tags=tags)
        rows.extend(dict(path=p,id=f"{p}#{mode}",mode=mode,source=src,syntactic_assertions=n) for mode in modes)
    if frozen and details!=known:raise ValueError("changed destructuring sealed admission")
    report=dict(pin=base.PIN,standalone=53832,support=294,tracked=54126,candidate_paths=count,whole_language=a.whole_language,
                admitted=len(details),admitted_details=details,enrolled_modes=len(rows),attempted_modes=0,refused=dict(refusal))
    print(json.dumps({k:report[k] for k in ("candidate_paths","admitted","enrolled_modes","refused")}),flush=True)
    if not a.inventory_only:
        if not a.chromium or not a.harness or not a.prior_ids:p.error("both engines and prior proof required")
        chrome,version,sha=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
        if sha!=substrate.CHROME_SHA:raise ValueError("wrong pinned Chromium")
        harness=a.harness.resolve()
        base.verify_harness(str(harness))
        actual=list(substrate.run(chrome,harness,rows,cmp.exact_helpers(a.repo)))
        paths=defaultdict(list)
        for x in actual:paths[x["path"]].append(x)
        good={k for k,rs in paths.items() if len(rs)==len(details[k]["modes"]) and all(r["zig"]==r["chromium"]=="match" for r in rs)}
        prior=set(json.loads(a.prior_ids.read_bytes()))
        if len(prior)!=3621:raise ValueError("wrong checkpoint count")
        report.update(attempted_modes=len(actual),browser=dict(version=version,sha256=sha),native_sha256=substrate.digest(harness.read_bytes()),
                      verified_all_required_modes=len(good),verified_ids=sorted(good),new_ids=sorted(good-prior),
                      unique_new_verified=len(good-prior),counts=base.summary(actual),results=actual)
        print(json.dumps({k:report[k] for k in ("counts","verified_all_required_modes","unique_new_verified")}),flush=True)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")


if __name__=="__main__":main()
