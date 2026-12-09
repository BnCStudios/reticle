"""Exact pinned Test262 callback Array cohort; all original bytes, bounded closed scripts."""
import argparse
from collections import Counter, defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess

ROOT=next(p for p in Path(__file__).resolve().parents
          if (p/"zig-browser-compliance-v5/standards/wide_js.py").is_file())
STD=ROOT/"zig-browser-compliance-v5/standards"
loader=importlib.util.spec_from_file_location("sealed_arrays_v43",STD/"goal-v43/array-wpt-v43.py")
prior_array=importlib.util.module_from_spec(loader)
loader.loader.exec_module(prior_array)
base=prior_array.base
Foundation=prior_array.FOUNDATION
Refusal=base.Refusal
METHODS=set("map filter reduce reduceRight some every forEach find findIndex findLast findLastIndex".split())
METHOD_ARRAYS={"map","filter"}
LEX=re.compile(prior_array.v42.AGGREGATE_LEX.pattern.replace("(?P<op>","(?P<op>=>|",1))


class Callbacks(prior_array.Arrays):
    """Allow only known native callback sites, safe local captures, and bounded loops."""

    def __init__(self,source,negative=None,extra_asserts=True):
        prev=base.LEX
        try:
            base.LEX=LEX
            Foundation.__init__(self,source,negative,extra_asserts)
        finally:
            base.LEX=prev
        self.functions=set()
        b=p=q=0
        for i,(kind,v,line) in enumerate(self.ts):
            if kind=="op":
                if v=="{": b+=1
                elif v=="}": b-=1
                elif v=="(": p+=1
                elif v==")": p-=1
                elif v=="[": q+=1
                elif v=="]": q-=1
            if v!="function" or b or p or q or i+1>=len(self.ts) or self.ts[i+1][0]!="name":
                continue
            previous=self.ts[i-1][1] if i else ""
            if previous in {"",";","}"} or (line and previous not in {"=",",","return"}):
                self.functions.add(self.ts[i+1][1])
        if self.functions & (base.PROTECTED|{"Test262Error"}) or len(self.functions)>16:
            raise Refusal("unsafe_callback_function_inventory")
        self.terms=0
        self.method_calls=Counter()
        self.callback_sites=0
        self.inline_count=0
        self.dynamic_asserts=0
        self.known_callable_bindings=set()
        self.inline_binding_scopes={}
        self.arrow_scopes=set()
        self.this_requirements=defaultdict(set)
        self.this_at_sites=defaultdict(set)

    @staticmethod
    def bounded_length(value):
        if value in {"true","false","null","undefined","NaN"}:
            return True
        quoted=len(value)>1 and value[0] in {chr(34),chr(39)} and value[-1]==value[0]
        if quoted:
            value=value[1:-1]
            if not value.isascii() or chr(92) in value or any(c in value for c in "\\"):
                return False
            value=value.strip(" \t\r\n\x0b\x0c")
        if value in {"Infinity","+Infinity"}:
            return False
        if value=="-Infinity":
            return True
        if re.fullmatch(r"0(?:[xX][0-9A-Fa-f]+|[bB][01]+|[oO][0-7]+)",value):
            return int(value,0)<=128
        if re.fullmatch(r"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[Ee][+-]?[0-9]+)?",value):
            return float(value)<=128
        # All other unescaped ASCII strings become NaN (ToLength zero).
        # Bare malformed number spellings aren't admitted here.
        return quoted

    def own_record_local(self,name):
        if not self.proven_local(name,True):
            return False
        return all(self.ts[i+2][1]=="{" for i,(_,v,_) in enumerate(self.ts[:-2])
                   if v==name and self.ts[i+1][1]=="=" and (i==0 or self.ts[i-1][1]!="."))

    def this_arg_kind(self,start,end):
        tokens=self.ts[start:end]
        if not tokens:
            return "unproved"
        kind,lead,_=tokens[0]
        if lead=="{" and self.literal_end(start,True)==end:
            return "record"
        if len(tokens)==1:
            if kind in {"number","string"} or lead in {"true","false"}:
                return "primitive"
            if kind=="name" and self.own_record_local(lead):
                return "record"
        if len(tokens)==2 and lead in {"+","-"} and tokens[1][0]=="number":
            return "primitive"
        return "unproved"

    def key(self,bracket=False):
        result=super().key(bracket)
        if result in METHODS:
            raise Refusal("callback_method_rebinding")
        return result

    def declare_name(self, *, parameter=False):
        if self.peek()=="Test262Error":
            raise Refusal("protected_Test262Error_binding")
        return super().declare_name(parameter=parameter)

    def inline_start(self):
        v=self.peek()
        if v=="function":
            return "function"
        if self.i+1<len(self.ts) and self.ts[self.i][0]=="name" and self.peek(1)=="=>":
            return "single_arrow"
        if v=="(":
            i=self.i+1
            while i<len(self.ts):
                kind,next_value,_=self.ts[i]
                if next_value==")":
                    return "arrow" if i+1<len(self.ts) and self.ts[i+1][1]=="=>" else None
                if kind!="name" and next_value!=",":
                    break
                i+=1
        return None

    def inline(self, style, depth):
        if len(self.scopes)!=1 or self.inductor is not None or self.inline_count>=16:
            raise Refusal("unproved_nested_inline_callback")
        self.inline_count+=1
        scope=f"@callback:{self.inline_count}"
        self.scopes.append(scope)
        self.locals.append(set())
        if style=="single_arrow":
            self.declare_name(parameter=True)
            self.need("=>")
        else:
            if style=="function":
                self.need("function")
                if self.peek()!="(":
                    name=self.name()
                    if name in base.PROTECTED or name in self.functions or name.startswith("$"):
                        raise Refusal("unsafe_inline_name")
            self.need("(")
            arity=0
            if not self.take(")"):
                while True:
                    n=self.declare_name(parameter=True)
                    arity+=1
                    if arity>4:
                        raise Refusal("callback_arity")
                    if not self.take(","):
                        break
                    if self.peek()==")":
                        break
                self.need(")")
            if style=="arrow":
                self.need("=>")
        if self.take("{"):
            while not self.take("}"):
                if not self.peek():
                    raise Refusal("truncated_inline_callback")
                self.statement(False,depth+1)
        elif style=="function":
            raise Refusal("ordinary_callback_requires_block")
        else:
            self.expr(depth+1)
        self.locals.pop()
        self.scopes.pop()
        if style!="function":
            self.arrow_scopes.add(scope)
        self.tags.add("callback-inline-"+style)
        return scope

    def ordinary_callback_argument(self,depth):
        style=self.inline_start()
        if style:
            return self.inline(style,depth+1)
        name=self.peek()
        if name not in self.functions and name not in self.known_callable_bindings:
            raise Refusal("callback_not_a_proven_local_callable")
        self.i+=1
        return self.inline_binding_scopes.get(name,name)

    def callback_args(self, method, depth, borrowed=False):
        if len(self.scopes)!=1 or self.inductor is not None:
            raise Refusal("unbounded_callback_nesting_or_iteration")
        self.callback_sites+=1
        if self.callback_sites>16:
            raise Refusal("callback_site_capacity")
        self.need("(")
        if borrowed:
            raw_receiver=self.peek()
            literal=self.literal_end(self.i,True)
            if literal is not None and literal<len(self.ts) and self.ts[literal][1]==",":
                if self.atom(depth+1) not in {"aggregate","array-object"} or self.i!=literal:
                    raise Refusal("unproved_callback_call_receiver")
            elif self.peek(1)=="," and self.proven_local(raw_receiver,True):
                self.i+=1
            else:
                raise Refusal("unproved_callback_call_receiver")
            self.need(",")
        scope=self.ordinary_callback_argument(depth)
        granted_this="unproved"
        if self.take(",") and self.peek()!=")":
            begin=self.i
            self.expr(depth+1)
            if method not in {"reduce","reduceRight"}:
                granted_this=self.this_arg_kind(begin,self.i)
            self.take(",")
        self.need(")")
        self.this_at_sites[scope].add(granted_this)
        self.tags.add("array-callback-"+method)
        if borrowed:
            self.tags.add("callback-borrowed-own-data")
        return "array-object" if method in METHOD_ARRAYS else "primitive"

    def atom(self,depth,allow_missing=False):
        if depth>28:
            raise Refusal("expression_depth")
        if self.inline_start():
            raise Refusal("function_value_outside_callback_or_declaration")
        if self.peek()=="this":
            comparisons={"==","!=","===","!=="}
            scope=self.scopes[-1]
            if len(self.scopes)==1:
                raise Refusal("unsafe_this_access")
            if self.peek(1)==".":
                self.i+=2
                name=self.peek()
                if name=="valueOf" and self.peek(1)=="(":
                    self.i+=1
                    self.need("(")
                    self.need(")")
                    self.this_requirements[scope].add("primitive")
                else:
                    self.key()
                    self.this_requirements[scope].add("record")
                if self.peek() in {".","[","("}:
                    raise Refusal("unsafe_this_continuation")
                self.tags.add("typed-callback-this")
                return "primitive"
            # Sloppy ordinary callback this might be Window. Never permit
            # alias/store/return/chaining for a non-proven receiver.
            if (self.peek(1) in {"[","("} or
                (self.peek(1) not in comparisons and self.peek(-1) not in comparisons|{"typeof"})):
                raise Refusal("unsafe_this_access")
            self.i+=1
            return "primitive"
        if (self.peek(),self.peek(1),self.peek(2),self.peek(3))==("Array",".","prototype",".") and self.peek(4) in METHODS:
            method=self.peek(4)
            self.i+=5
            self.cost[self.scopes[-1]]+=1
            if self.peek()=="." and self.peek(1) in {"name","length"}:
                self.i+=2
                self.tags.add("array-callback-meta-"+method)
                return self.postfix("primitive",depth)
            if self.peek()=="." and self.peek(1)=="call":
                self.i+=2
                return self.postfix(self.callback_args(method,depth,borrowed=True),depth)
            if not allow_missing:
                raise Refusal("callback_method_value_outside_typeof")
            self.tags.add("array-callback-typeof-"+method)
            return "function"
        return super().atom(depth,allow_missing)

    def postfix(self,value,depth):
        while True:
            if self.peek()=="." and self.peek(2)=="(" and self.peek(1) in METHODS|prior_array.METHODS:
                if value not in {"reference","property","aggregate","array-object","primitive"}:
                    raise Refusal("unproved_array_method_receiver")
                method=self.peek(1)
                self.i+=2
                if method in METHODS:
                    value=self.callback_args(method,depth)
                else:
                    self.note_call(method)
                    self.args_limited(depth,limit=4 if method=="concat" else 32)
                    self.tags.add("array-native-"+method)
                    value="array-object" if method in prior_array.RETURNS_ARRAY else "primitive"
                continue
            if self.take("."):
                if value=="function":
                    raise Refusal("unapproved_dot_member")
                self.key()
                self.tags.add("ordinary-property")
                value="property"
                continue
            if self.take("["):
                if value=="function":
                    raise Refusal("function_value_not_closed")
                self.key(True)
                self.need("]")
                self.tags.add("ordinary-property")
                value="property"
                continue
            break
        if self.peek()=="(":
            raise Refusal("unapproved_member_call")
        if self.peek() in ("++","--") and not self.newline():
            if value!="reference" or self.inductor is not None and self.peek(-1) in (self.inductor,")"):
                raise Refusal("unsafe_update_target")
            self.i+=1
            self.tags.add("assignment-update")
            value="primitive"
        return value

    def statement(self,top,depth):
        if self.peek() in {"var","let","const"} and len(self.scopes)==1:
            self.cost[self.scopes[-1]]+=1
            kind=self.peek()
            self.i+=1
            while True:
                name=self.declare_name()
                if self.take("="):
                    style=self.inline_start()
                    if style:
                        self.inline_binding_scopes[name]=self.inline(style,depth+1)
                        self.known_callable_bindings.add(name)
                    else:
                        self.expr()
                elif kind=="const":
                    raise Refusal("const_initializer")
                if not self.take(","):
                    break
            self.semicolon()
            return
        if self.peek()=="assert" and len(self.scopes)>1:
            # The fixture's callback assertion executions are measured
            # independently by Chromium. Do not assume cardinality from
            # array length: skipped holes and short-circuit affect it.
            before=self.asserts
            self.assertion()
            self.dynamic_asserts+=self.asserts-before
            self.asserts=before
            return
        return super().statement(top,depth)

    def validate_this_observations(self):
        direct_calls={target for edges in self.edges.values() for target in edges}
        for scope,requirements in self.this_requirements.items():
            if scope in self.arrow_scopes or scope in direct_calls or self.this_at_sites[scope]!=requirements or len(requirements)!=1:
                raise Refusal("unproved_callback_this_receiver")

    def program(self):
        # Use the sealed scalar/array property restrictions but a distinct
        # array-callback witness, including metadata-only assertions.
        for i,(kind,v,_) in enumerate(self.ts[:-2]):
            if kind in {"name","string"} and v.strip(chr(34)+chr(39))=="length" and self.ts[i+1][1]==":":
                if not self.closed_length_at(i+2,{",","}"}):
                    raise Refusal("array_like_length_not_closed")
        # Base must not reject a file merely because its assertions are
        # exclusively inside callbacks. Actual observation cannot be zero.
        self.asserts+=1
        count,tags=Foundation.program(self)
        self.validate_this_observations()
        count-=1
        if not any(t.startswith("array-callback-") for t in tags):
            raise Refusal("no_array_callback_witness")
        if count<=0 and self.dynamic_asserts==0:
            raise Refusal("no_observable_assertion")
        if self.dynamic_asserts:
            if not self.callback_sites:
                raise Refusal("unreachable_callback_assertions")
            self.tags.add("callback-runtime-assertion-cardinality")
        return count,sorted(self.tags)


def classify(raw):
    saved=base.Closed
    try:
        base.Closed=Callbacks
        source,expect,modes,tags=base.classify(raw,extra_asserts=True)
    finally:
        base.Closed=saved
    if not isinstance(expect,dict):
        raise Refusal("callback_negative_outside_scope")
    if "callback-runtime-assertion-cardinality" in tags:
        expect={"assertions_min":max(1,expect["assertions"]),"runtime_callback_assertions":True}
    return source,expect,modes,tags


def previous_union(v41,v42,v43):
    before=prior_array.prior_union(v41,v42)
    sealed=json.loads(v43.read_bytes())
    if sealed["pin"]!=base.PIN or sealed["previous"]!=868 or sealed["verified"]!=1511:
        raise ValueError("Wrong v43 coverage seal")
    results=before|{k for lane in sealed["lanes"] for k in lane["files"]}
    if len(results)!=1511:
        raise ValueError("Wrong exact prior ID cardinality")
    return results


def replay(browser,harness,rows):
    for i in range(0,len(rows),75):
        current=rows[i:i+75]
        observed=base.run_browser(browser,current)
        for row,ref in zip(current,observed,strict=True):
            try:
                run=base.run_native(harness,row)
            except (ValueError,RuntimeError,OSError,subprocess.SubprocessError):
                run=None
            expectation=row["expectation"]
            if expectation.get("runtime_callback_assertions"):
                ok=(ref["entered"] and ref["error"] is None and ref["phase"] is None
                    and not ref["assertion_failed"] and expectation["assertions_min"]<=ref["assertions"]<=2048)
                expected={"assertions":ref["assertions"]} if ok else None
            else:
                expected=expectation
            yield {**{k:v for k,v in row.items() if k!="source"},"bound_expectation": expected,
                   "zig":base.status(run,expected,True) if run and expected else "error",
                   "chromium":base.status(ref,expected,False) if expected else "reference_gap",
                   "zig_observed":run,"chromium_observed":ref}


def authored_controls(browser,harness):
    design=[
        ("sparse-loop-assertion-cardinality","var saw=0; var a=[1,,3]; a.forEach(function(v,i){assert.sameValue(v,i+1); saw++;}); assert.sameValue(saw,2);",3,True),
        ("typed-this-own-record","var ctx={threshold:3}; function actual(v){return v>this.threshold;} assert.sameValue([2,4].some(actual,ctx),true);",1,True),
        ("typed-this-primitive-box","function actual(v){return this.valueOf()===1;} assert.sameValue([4].every(actual,1),true);",1,True),
        ("intentionally-wrong-callback-assertion","[1,2].forEach(function(v){assert.sameValue(v,2);});",1,False),
    ]
    rows=[]
    for name,source,count,passes in design:
        Callbacks(source,extra_asserts=True).program()
        for mode in ("strict","non_strict"):
            rows.append({"path":name,"id":f"authored:{name}#{mode}","source":source,"mode":mode,
                         "expectation":{"assertions":count},"expected_pass":passes})
    observed=list(replay(browser,harness,rows))
    for r in observed:
        n=r["zig_observed"]
        b=r["chromium_observed"]
        want=r["expectation"]["assertions"]
        valid=(r["zig"]==r["chromium"]=="match" if r["expected_pass"] else
               n is not None and n["assertion_failed"] and b["assertion_failed"] and n["assertions"]==b["assertions"]==want)
        r["verified_control"]=bool(valid)
    refusals={
        "ambient-this-alias":"var leaked; [1].forEach(function(){leaked=this;}); assert.sameValue(typeof leaked,'object');",
        "ambient-this-property":"function f(){return this.x;} assert.sameValue([1].some(f),false);",
        "unknown-callback":"var outer={}; [1].forEach(outer.callback); assert.sameValue(1,1);",
        "recursive-callback-method":"var fn=function(){[1].forEach(fn);}; [1].forEach(fn); assert.sameValue(1,1);",
        "positive-length-infinity":"var a={length:'Infinity'}; function f(){return 1;} assert.sameValue(Array.prototype.some.call(a,f),true);",
    }
    guard_controls=[]
    for name,source in refusals.items():
        try:
            Callbacks(source,extra_asserts=True).program()
        except Refusal as e:
            guard_controls.append({"id":name,"refused":True,"reason":str(e)})
        else:
            raise ValueError("Closed callback boundary accepted: "+name)
    return observed,guard_controls


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ("repo","output","chromium","harness","prior-v41","prior-v42","prior-v43"):
        parser.add_argument("--"+name,type=Path,required=name in {"repo","output"})
    parser.add_argument("--inventory-only",action="store_true")
    args=parser.parse_args()
    choices=base.inventory(args.repo)
    if len(choices)!=54126:
        raise ValueError("Pinned corpus count differs")
    candidates=[(k,oid) for k,oid in choices if k.startswith("test/built-ins/Array/prototype/")
                and k.split("/")[4] in METHODS and "_FIXTURE" not in k.rsplit("/",1)[-1]]
    refused=Counter(); groups=Counter(); admitted={}; enrolled=[]
    for path,oid,raw in base.all_blobs(args.repo,candidates):
        if raw is None:
            raise ValueError("Missing sealed bytes")
        try:
            source,expectation,modes,tags=classify(raw)
        except Refusal as exc:
            refused[str(exc)]+=1
            continue
        groups[path.split("/")[4]]+=1
        admitted[path]={"sha256":hashlib.sha256(raw).hexdigest(),"blob":oid,"modes":modes,"tags":tags}
        for mode in modes:
            enrolled.append({"path":path,"id":f"{path}#{mode}","mode":mode,"source":source,"expectation":expectation})
    report={"schema":1,"pin":base.PIN,"revision":base.PIN,"tracked":54126,"standalone":53832,
            "support":294,"candidate_array_callback_files":len(candidates),"admitted_files":len(admitted),
            "enrolled_modes":len(enrolled),"admitted_details":admitted,"admitted_groups":dict(groups),
            "refused":dict(refused)}
    print(json.dumps({k:report[k] for k in ("candidate_array_callback_files","admitted_files","enrolled_modes","admitted_groups","refused")}),flush=True)
    if not args.inventory_only:
        if any(getattr(args,k) is None for k in ("chromium","harness","prior_v41","prior_v42","prior_v43")):
            parser.error("paired results require both engines and the prior three authenticated reports")
        before=previous_union(args.prior_v41,args.prior_v42,args.prior_v43)
        chrome,version,sha=base.chromium_identity(args.chromium,base.CHROMIUM_VERSION)
        if sha!=base.CHROMIUM_SHA:
            raise ValueError("Wrong pinned Chromium")
        harness=args.harness.resolve(strict=True)
        base.verify_harness(str(harness))
        smoke,guard_controls=authored_controls(chrome,harness)
        actual=list(replay(chrome,harness,enrolled))
        bypath=defaultdict(list)
        for row in actual:
            bypath[row["path"]].append(row)
        verified={path for path,items in bypath.items() if sorted(r["mode"] for r in items)==sorted(admitted[path]["modes"])
                  and all(r["zig"]==r["chromium"]=="match" for r in items)}
        new=verified-before
        report.update(browser={"version":version,"sha256":sha},native_sha256=hashlib.sha256(harness.read_bytes()).hexdigest(),
                      attempted_modes=len(actual),counts=base.summary(actual),verified_ids=sorted(verified),
                      verified_all_required_modes=len(verified),unique_new_verified=len(new),new_ids=sorted(new),
                      overlap_not_verified=sorted((set(admitted)&before)-verified),results=actual,
                      authored_controls=smoke,guard_controls=guard_controls,
                      authored_controls_verified=sum(r["verified_control"] for r in smoke))
        print(json.dumps({k:report[k] for k in ("counts","verified_all_required_modes","unique_new_verified")}),flush=True)
    args.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")


if __name__=="__main__":
    main()
