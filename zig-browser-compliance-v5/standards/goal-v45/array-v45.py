"""Replay bounded native Array copy, sort and flatten cohorts from exact Test262 bytes."""
import argparse
from collections import Counter, defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path

S=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location("sealed_v44_compare",S/"goal-v44/array-compare-v44.py")
compare=importlib.util.module_from_spec(spec)
spec.loader.exec_module(compare)
cb=compare.callback
base=compare.base
Refusal=base.Refusal
NEW=set("splice toSpliced with toReversed sort toSorted flat flatMap toString".split())
CALLBACK=set("sort toSorted flatMap".split())
SCALAR=set("undefined null true false".split())
BOXES={"Boolean","Number","String"}
ARRAY_MEMBERS=NEW|cb.METHODS|cb.prior_array.METHODS
OWN_CHECKS={"hasOwnProperty","propertyIsEnumerable"}


class Expanded(compare.CompareArray):
    def __init__(self,*args,**kwargs):
        super().__init__(*args,**kwargs)
        self.in_throws=False
        self.thunk_witness=0
        self.legacy_guards=0
        if self.functions & ({"TypeError","RangeError"}|BOXES):
            raise Refusal("protected_intrinsic_function")

    def declare_name(self, *, parameter=False):
        if self.peek() in {"TypeError","RangeError","Boolean","Number","String"}:
            raise Refusal("protected_intrinsic_binding")
        return super().declare_name(parameter=parameter)

    def assertion(self):
        if [self.peek(j) for j in range(3)]!=["assert",".","throws"]:
            return super().assertion()
        if len(self.scopes)!=1 or self.inductor is not None or self.in_throws:
            raise Refusal("unproved_nested_assert_throws")
        self.i+=3
        self.need("(")
        if self.peek() not in {"TypeError","RangeError"}:
            raise Refusal("unproved_error_observation")
        self.i+=1
        self.need(",")
        ordinary=self.take("function")
        self.need("(")
        self.need(")")
        if not ordinary:
            self.need("=>")
        block=self.take("{")
        if ordinary and not block:
            raise Refusal("throw_thunk_requires_block")
        witness=self.thunk_witness+sum(self.method_calls.values())
        begin=self.i
        self.in_throws=True
        self.expr(1)
        self.in_throws=False
        if [v[1] for v in self.ts[begin:begin+2]]==["new","Array"]:
            self.thunk_witness+=1
        if self.thunk_witness+sum(self.method_calls.values())!=witness+1:
            raise Refusal("throws_requires_single_array_expression")
        if block:
            self.take(";")
            self.need("}")
        if self.take(",") and self.peek()!=")":
            self.expr(1)
        self.need(")")
        self.asserts+=self.assertion_multiplier
        self.tags.add("pinned-assert-throws")
        self.semicolon()

    def statement(self,top,depth):
        if self.peek() in {chr(34)+"use strict"+chr(34),chr(39)+"use strict"+chr(39)}:
            if len(self.scopes)!=2 or self.control_depth or self.peek(-1)!="{" or self.peek(1)!=";":
                raise Refusal("unproved_strict_directive")
            self.i+=2
            self.tags.add("explicit-local-strict-mode")
            return
        binding=self.peek()
        prop=self.peek(2)
        if (self.peek(1)=="." and prop in ARRAY_MEMBERS and self.peek(3)=="=" and 
                [self.peek(j) for j in range(4,9)]==["Array",".","prototype",".",prop]):
            if len(self.scopes)!=1 or self.inductor is not None or not self.own_record_local(binding):
                raise Refusal("unproved_local_array_method_alias")
            self.i+=9
            self.semicolon()
            self.tags.add("array-v45-own-method-alias-"+prop)
            return
        if self.peek()!="throw":
            return super().statement(top,depth)
        if not self.control_depth or len(self.scopes)!=1 or self.in_throws:
            raise Refusal("unguarded_array_test_failure")
        self.i+=1
        if self.newline():
            raise Refusal("legacy_throw_line_break")
        self.need("new")
        self.need("Test262Error")
        self.need("(")
        if not self.take(")"):
            self.expr(depth+1)
            self.need(")")
        self.semicolon()
        self.legacy_guards+=1
        self.tags.add("legacy-guarded-Test262Error")

    def literal_end(self,at,allow_record):
        if (allow_record and at+3<len(self.ts) and self.ts[at][1]=="new"
                and self.ts[at+1][1] in BOXES and self.ts[at+2][1]=="("):
            begin=at+3
            if self.ts[begin][1]==")":
                return begin+1
            end=self.small_primitive_at(begin)
            if end is not None and end<len(self.ts) and self.ts[end][1]==")":
                return end+1
        return super().literal_end(at,allow_record)

    def key(self, bracket=False):
        key=super().key(bracket)
        if key in NEW:
            raise Refusal("new_method_rebinding")
        return key

    def small_primitive_at(self,i):
        if i>=len(self.ts):
            return None
        kind,v,_=self.ts[i]
        if kind=="number" or v in SCALAR|{"NaN","Infinity"}:
            return i+1
        if v in {"-","+"} and i+1<len(self.ts) and self.ts[i+1][0]=="number":
            return i+2
        if kind=="string" and len(v)<=130:
            return i+1
        return None

    def proven_scalar_local(self,name):
        if not self.bound(name):
            return False
        assigned=False
        for i,(kind,token,_) in enumerate(self.ts):
            if kind!="name" or token!=name or (i and self.ts[i-1][1]=="."):
                continue
            prev=self.ts[i-1][1] if i else ""
            nex=self.ts[i+1][1] if i+1<len(self.ts) else ""
            if {prev,nex}&{"++","--"}:
                return False
            if nex in base.ASSIGN:
                end=self.small_primitive_at(i+2)
                if nex!="=" or end is None or end<len(self.ts) and self.ts[end][1] not in {";",",","}"}:
                    return False
                assigned=True
            elif prev in {"var","let","const"}:
                return False
        return assigned

    def closed_length_binding(self,name):
        if not self.proven_scalar_local(name):
            return False
        assigned=False
        for i,(kind,token,_) in enumerate(self.ts[:-2]):
            if kind=="name" and token==name and (not i or self.ts[i-1][1]!=".") and self.ts[i+1][1]=="=":
                if not self.closed_length_at(i+2,{";",",","}"}):
                    return False
                assigned=True
        return assigned

    def closed_receiver(self,depth,delimiters,allow_scalar=False):
        begin=self.i
        lead=self.peek()
        end=self.literal_end(begin,True)
        if end is not None and end<len(self.ts) and self.ts[end][1] in delimiters:
            if self.atom(depth+1) not in {"aggregate","array-object","box"} or self.i!=end:
                raise Refusal("unproved_receiver_literal")
            return
        if self.peek(1) in delimiters and self.proven_local(lead,True):
            self.i+=1
            return
        if allow_scalar:
            if self.peek(1) in delimiters and self.proven_scalar_local(lead):
                self.i+=1
                return
            end=self.small_primitive_at(begin)
            if end is not None and end<len(self.ts) and self.ts[end][1] in delimiters:
                self.i=end
                return
        raise Refusal("unproved_receiver")

    def callback_args(self, method, depth, borrowed=False):
        if len(self.scopes)!=1 or self.inductor is not None:
            raise Refusal("unbounded_callback_nesting_or_iteration")
        self.callback_sites+=1
        if self.in_throws:
            self.thunk_witness+=1
        if self.callback_sites>16:
            raise Refusal("callback_site_capacity")
        self.need("(")
        if borrowed and self.peek()==")" and not self.in_throws:
            raise Refusal("missing_borrowed_callback_receiver")
        if borrowed and self.peek()!=")":
            self.closed_receiver(depth,{",",")"},allow_scalar=True)
            if self.peek()!=")":
                self.need(",")
        if self.in_throws:
            if self.take(")"):
                self.tags.add("array-callback-"+method)
                return "array-object" if method in cb.METHOD_ARRAYS else "primitive"
            end=self.small_primitive_at(self.i)
            if end is not None and end<len(self.ts) and self.ts[end][1] in {",",")"}:
                self.i=end
                scope=None
            elif (self.peek(1) in {",",")"} and self.proven_local(self.peek(),True)
                  and self.peek() not in self.functions|self.known_callable_bindings):
                self.i+=1
                scope=None
            elif self.peek() in {"[","{"}:
                self.closed_receiver(depth,{",",")"})
                scope=None
            else:
                scope=self.ordinary_callback_argument(depth)
        else:
            scope=self.ordinary_callback_argument(depth)
        granted="unproved"
        if self.take(",") and self.peek()!=")":
            begin=self.i
            self.expr(depth+1)
            if method not in {"reduce","reduceRight"}:
                granted=self.this_arg_kind(begin,self.i)
            self.take(",")
        self.need(")")
        if scope is not None:
            self.this_at_sites[scope].add(granted)
        self.tags.update({"array-callback-"+method,"callback-borrowed-closed-receiver"})
        return "array-object" if method in cb.METHOD_ARRAYS else "primitive"

    def new_args(self, method,depth,borrowed=False):
        if len(self.scopes)!=1 or self.inductor is not None:
            raise Refusal("unproved_new_method_nesting")
        self.note_call(method)
        if self.method_calls[method]>8:
            raise Refusal("new_array_method_capacity")
        self.need("(")
        if borrowed:
            self.closed_receiver(depth,{",",")"},allow_scalar=True)
            if not self.take(","):
                self.need(")")
                if method=="flatMap" and not self.in_throws:
                    raise Refusal("missing_flatmap_callback")
                return "array-object"
        if self.take(")"):
            if method=="flatMap" and not self.in_throws:
                raise Refusal("missing_flatmap_callback")
            return "array-object"
        if method in CALLBACK:
            if method!="flatMap" and self.peek()=="undefined" and self.peek(1) in {",",")"}:
                self.i+=1
            elif self.in_throws and self.peek() in {"[","{"}:
                self.closed_receiver(depth,{",",")"})
            elif self.in_throws and self.small_primitive_at(self.i) is not None:
                self.i=self.small_primitive_at(self.i)
            else:
                scope=self.ordinary_callback_argument(depth)
                given="unproved"
                if method=="flatMap" and self.take(",") and self.peek()!=")":
                    begin=self.i
                    self.expr(depth+1)
                    given=self.this_arg_kind(begin,self.i)
                self.this_at_sites[scope].add(given)
                self.callback_sites+=1
            self.take(",")
            self.need(")")
            return "array-object"
        n=0
        while True:
            self.expr(depth+1)
            n+=1
            if n>8:
                raise Refusal("new_array_argument_capacity")
            if not self.take(",") or self.peek()==")":
                break
        self.need(")")
        return "array-object"

    def atom(self,depth,allow_missing=False):
        if [self.peek(j) for j in range(3)]==["{","length","}"] and self.closed_length_binding("length"):
            self.i+=3
            self.cost[self.scopes[-1]]+=1
            self.tags.add("bounded-length-record-shorthand")
            return self.postfix("aggregate",depth)
        if self.peek()=="new" and self.peek(1) in BOXES:
            end=self.literal_end(self.i,True)
            if end is None:
                if self.peek(2) in {".","(","["}:
                    raise Refusal("unproved_box_constructor")
                end=self.i+2
            self.tags.add("array-boxed-receiver")
            self.i=end
            return self.postfix("box",depth)
        if self.peek() in BOXES|{"Array"} and self.peek(-1)=="instanceof":
            self.i+=1
            self.tags.add("boxed-instanceof")
            return "primitive"
        if ([self.peek(j) for j in range(4)]==["Object",".","prototype","."] and self.peek(4) in OWN_CHECKS
                and self.peek(5)=="." and self.peek(6)=="call"):
            self.i+=7
            self.cost[self.scopes[-1]]+=1
            self.need("(")
            self.expr(depth+1)
            self.need(",")
            self.expr(depth+1)
            self.need(")")
            self.tags.add("array-v45-own-slot-check")
            return self.postfix("primitive",depth)
        if self.peek()=="Object" and self.peek(1)=="." and self.peek(2) in {"setPrototypeOf","create"}:
            if len(self.scopes)!=1 or self.inductor is not None:
                raise Refusal("unproved_local_prototype_lifetime")
            method=self.peek(2)
            self.i+=3
            self.cost[self.scopes[-1]]+=1
            self.need("(")
            if method=="create" and self.peek()=="null":
                self.i+=1
            else:
                self.closed_receiver(depth,{")"} if method!="setPrototypeOf" else {","})
            if method=="setPrototypeOf":
                self.need(",")
                if self.peek()=="null":
                    self.i+=1
                else:
                    self.closed_receiver(depth,{")"})
            self.need(")")
            self.tags.add("array-v45-owned-prototype-"+method)
            return self.postfix("aggregate" if method=="create" else "primitive",depth)
        if self.peek()=="Array" and self.peek(1)=="." and self.peek(2) in {"from","isArray"}:
            method=self.peek(2); self.i+=3
            self.cost[self.scopes[-1]]+=1
            self.tags.add("array-v45-static-"+method)
            if self.peek()=="." and self.peek(1) in {"name","length"}:
                self.i+=2
                return self.postfix("primitive",depth)
            if self.peek()!="(" and allow_missing:
                return "function"
            if method=="isArray":
                if [self.peek(j) for j in range(5)]==["(","Array",".","prototype",")"]:
                    self.i+=5
                    self.tags.add("array-v45-exact-prototype-brand")
                else:
                    self.args_limited(depth,limit=4)
                return self.postfix("primitive",depth)
            if len(self.scopes)!=1 or self.inductor is not None:
                raise Refusal("unproved_array_from_nesting")
            if self.in_throws:
                self.thunk_witness+=1
            self.need("(")
            if self.take(")"):
                if not self.in_throws:
                    raise Refusal("missing_array_from_input")
                return "array-object"
            self.closed_receiver(depth,{",",")"},allow_scalar=True)
            if self.take(",") and self.peek()!=")":
                if self.peek()=="undefined" and self.peek(1) in {",",")"}:
                    self.i+=1
                elif self.in_throws and self.small_primitive_at(self.i) is not None:
                    self.i=self.small_primitive_at(self.i)
                else:
                    scope=self.ordinary_callback_argument(depth)
                    given="unproved"
                    if self.take(",") and self.peek()!=")":
                        begin=self.i
                        self.expr(depth+1)
                        given=self.this_arg_kind(begin,self.i)
                    self.callback_sites+=1
                    self.this_at_sites[scope].add(given)
                self.take(",")
            self.need(")")
            return self.postfix("array-object",depth)
        if [self.peek(j) for j in range(4)]==["Array",".","prototype","."] and self.peek(4) in NEW:
            method=self.peek(4); self.i+=5
            self.cost[self.scopes[-1]]+=1
            self.tags.add("array-v45-"+method)
            if self.peek()=="." and self.peek(1) in {"name","length"}:
                self.i+=2
                return self.postfix("primitive",depth)
            if self.peek()=="." and self.peek(1)=="call":
                self.i+=2
                return self.postfix(self.new_args(method,depth,borrowed=True),depth)
            if not allow_missing:
                raise Refusal("new_method_value_outside_typeof")
            return "function"
        return super().atom(depth,allow_missing)

    def postfix(self,value,depth):
        # Keep existing guarded postfix processing for any chain once the new
        # method branch is consumed. No computed method dispatch.
        while self.peek()=="." and self.peek(1) in NEW|OWN_CHECKS and self.peek(2)=="(":
            if value not in {"reference","property","aggregate","array-object","primitive"}:
                raise Refusal("unproved_new_array_method_receiver")
            method=self.peek(1); self.i+=2
            self.tags.add("array-v45-"+method)
            if method in OWN_CHECKS:
                self.args_limited(depth,limit=1)
                value="primitive"
            else:
                value=self.new_args(method,depth)
        return super().postfix(value,depth)

    def program(self):
        for i,(kind,v,_) in enumerate(self.ts[:-2]):
            if kind in {"name","string"} and v.strip(chr(34)+chr(39))=="length" and self.ts[i+1][1]==":":
                if not self.closed_length_at(i+2,{",","}"}):
                    rhs=self.ts[i+2][1]
                    if i+3>=len(self.ts) or self.ts[i+3][1] not in {",","}"} or not self.closed_length_binding(rhs):
                        raise Refusal("array_like_length_not_closed")
        self.asserts+=1
        count,tags=cb.Foundation.program(self)
        self.validate_this_observations()
        count-=1
        if not any(t.startswith(("array-v45-","array-callback-","array-native-","pinned-compareArray")) for t in tags):
            raise Refusal("no_array_v45_witness")
        if count<=0 and self.dynamic_asserts==0 and not self.legacy_guards:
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
    if includes not in ([],["compareArray.js"]):
        raise Refusal("requires_external_harness")
    flags=[v for v in (metadata.get("flags") or []) if v!="generated"]
    if flags not in ([],["noStrict"],["onlyStrict"]) or metadata.get("negative"):
        raise Refusal("unsupported_mode_or_negative")
    if "__zig_test262_phase_start_v16" in fixture:
        raise Refusal("unsafe_directive_or_marker")
    checked=Expanded(fixture,extra_asserts=True)
    aggregate_globals=cb.prior_array.v42.Aggregates.expr.__globals__
    original_operators=aggregate_globals["BINARY"]
    try:
        aggregate_globals["BINARY"]=original_operators|{"instanceof"}
        count,tags=checked.program()
        for i in range(len(checked.ts)-1):
            if checked.ts[i][1]=="instanceof" and checked.ts[i+1][1] not in BOXES|{"Array"}:
                raise Refusal("unproved_instanceof_rhs")
    finally:
        aggregate_globals["BINARY"]=original_operators
    if not includes and checked.compare_calls and any(t[1]=="compareArray" and (i==0 or checked.ts[i-1][1]!=".")
        for i,t in enumerate(checked.ts)):
        raise Refusal("nonincluded_global_compareArray")
    modes=["strict"] if flags==["onlyStrict"] else ["non_strict"] if flags==["noStrict"] else ["non_strict","strict"]
    expected={"assertions":count} if "callback-runtime-assertion-cardinality" not in tags else {
        "assertions_min":max(1,count),"runtime_callback_assertions":True}
    return fixture,expected,modes,tags


def controls(browser,harness):
    cases=[
        ("boxed-this-value", "function f(){return this.valueOf()===1;} assert.sameValue([2].every(f,1),true);",True),
        ("primitive-borrow", "assert.sameValue(Array.prototype.every.call(false,()=>false),true);",True),
        ("native-copy-sparse-to-dense", "var a=[1,,3]; var b=a.toReversed(); assert.sameValue(1 in a,false); assert.sameValue(1 in b,true); assert.compareArray(b,[3,undefined,1]);",True),
        ("mutating-sort-stable-record", "var a=[{n:1,t:'a'},{n:0,t:'b'},{n:1,t:'c'}]; a.sort((x,y)=>x.n-y.n); assert.sameValue(a[1].t,'a'); assert.sameValue(a[2].t,'c');",True),
        ("synchronous-from-array-iterator-live-length", "var a=[1,2,3]; var v=Array.from(a,function(x,i){if(i===0) a.length=1;return x;}); assert.compareArray(v,[1]);",True),
        ("synchronous-from-record-length-snapshot", "var a={length:3,0:1,1:2,2:3}; var v=Array.from(a,function(x,i){if(i===0) a.length=1;return x;}); assert.compareArray(v,[1,2,3]);",True),
        ("synchronous-from-unicode-code-points", "assert.compareArray(Array.from('🙂z'),['🙂','z']);",True),
        ("array-nonmutating-method-alias-own-receiver", "var a={length:2,0:'z',1:'a'}; a.indexOf=Array.prototype.indexOf; assert.sameValue(a.indexOf('a'),1);",True),
        ("array-borrow-observes-inherited-ordinary-index", "var p={length:2,0:'a'}; var a={}; Object.setPrototypeOf(a,p); assert.sameValue(Array.prototype.includes.call(a,'a'),true);",True),
        ("array-method-alias-own-receiver", "var a={length:2,0:'z',1:'a'}; a.sort=Array.prototype.sort; a.sort(); assert.sameValue(a[0],'a');",True),
        ("typed-error-no-callback", "assert.throws(TypeError,function(){[1].map();});",True),
        ("typed-error-deliberate-wrong-kind", "assert.throws(RangeError,function(){[1].map();});",False),
        ("deliberately-false-copy", "assert.sameValue([1,2].toReversed()[0],1);",False),
    ]
    rows=[]
    for name,source,pass_expected in cases:
        # Metadata is authored here only to route the same closed gate.
        src="/*---\ndescription: authored control\n---*/\n"+source
        validated,expect,modes,_=classify(src.encode())
        for mode in modes:
            rows.append({"path":name,"id":f"authored:{name}#{mode}","mode":mode,
                         "source":validated,"expectation":expect,"pass_expected":pass_expected})
    observed=list(cb.replay(browser,harness,rows))
    for row in observed:
        z=row["zig_observed"]; c=row["chromium_observed"]
        row["verified_control"]=(row["zig"]==row["chromium"]=="match" if row["pass_expected"] else
                                bool(z and c and z["assertion_failed"] and c["assertion_failed"] and
                                     z["assertions"]==c["assertions"]==row["expectation"]["assertions"]))
    refusals={
        "array-prototype-write":"Array.prototype.sort=0; [1].sort(); assert.sameValue(1,1);",
        "prototype-return-cannot-escape":"var a={}; var p=Object.getPrototypeOf(a); p.x=1; assert.sameValue(a.x,1);",
        "foreign-method-alias":"var a={}; a.pop=Array.prototype.shift; assert.sameValue(a.pop(),undefined);",
        "async-is-not-synchronous":"assert.sameValue(Array.fromAsync([1]).length,1);",
        "unproved-exotic-iterator":"var a={}; a[Symbol.iterator]=()=>{}; Array.from(a); assert.sameValue(1,1);",
        "unbounded-borrowed-length":"var a={length:Infinity}; assert.sameValue(Array.prototype.every.call(a,x=>true),true);",
        "throws-body-has-host-call":"assert.throws(TypeError,()=>fetch('/'));",
        "throws-body-has-two-methods":"assert.throws(TypeError,()=>[1].sort().map());",
        "arbitrary-exception-constructor":"function E(){} assert.throws(E,()=>[1].map());",
        "borrowed-resolved-ambient":"assert.sameValue(Array.prototype.filter.call(document,x=>true).length,0);",
    }
    guards=[]
    for name,source in refusals.items():
        try:
            classify(("/*---\ndescription: blocked control\n---*/\n"+source).encode())
        except Refusal as exc:
            guards.append({"id":name,"refused":True,"reason":str(exc)})
        else:
            raise ValueError("Closed scope admitted forbidden fixture: "+name)
    return observed,guards


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("repo","output","chromium","harness"):
        p.add_argument("--"+name,type=Path,required=name in {"repo","output"})
    p.add_argument("--inventory-only",action="store_true")
    a=p.parse_args()
    inventory=base.inventory(a.repo)
    if len(inventory)!=54126:
        raise ValueError("Wrong pinned inventory")
    before=cb.previous_union(*[S/x for x in ("goal-v41/test262-union.json","goal-v42/test262-progress.json","goal-v43/test262-progress.json")])
    v44=json.loads((S/"goal-v44/test262-progress.json").read_bytes())
    before|={x for lane in v44["lanes"] for x in lane["files"]}
    if v44["pin"]!=base.PIN or len(before)!=v44["verified"] or len(before)!=2434:
        raise ValueError("Wrong authenticated v44 coverage")
    def candidate(name):
        parts=name.split("/")
        if parts[:3]!=["test","built-ins","Array"] or "_FIXTURE" in parts[-1]:
            return False
        return (len(parts)>5 and parts[3]=="prototype" and parts[4] in NEW|cb.METHODS|cb.prior_array.METHODS
                or len(parts)==5 and parts[3] in {"from","isArray","of"}
                or len(parts)==4 and parts[3].endswith(".js"))
    candidates=[(name,oid) for name,oid in inventory if candidate(name)]
    totals=Counter(); refusals=Counter(); refused_by_group=defaultdict(Counter); admitted={}; rows=[]
    for path,oid,raw in base.all_blobs(a.repo,candidates):
        if raw is None:
            raise ValueError("Missing sealed original bytes")
        dirs=path.split("/")
        conventional=dirs[4] if len(dirs)>5 else dirs[3] if len(dirs)==5 else "Array"
        try:
            fixture,expected,modes,tags=classify(raw)
        except Refusal as exc:
            refusals[str(exc)]+=1
            refused_by_group[conventional][str(exc)]+=1
            continue
        totals[conventional]+=1
        admitted[path]={"sha256":hashlib.sha256(raw).hexdigest(),"blob":oid,"modes":modes,"tags":tags}
        for mode in modes:
            rows.append({"path":path,"id":f"{path}#{mode}","mode":mode,"source":fixture,"expectation":expected})
    report={"schema":1,"pin":base.PIN,"revision":base.PIN,"tracked":54126,"standalone":53832,"support":294,
            "candidate_array_files":len(candidates),"admitted_files":len(admitted),"admitted_details":admitted,
            "enrolled_modes":len(rows),"admitted_groups":dict(totals),"refused":dict(refusals),"refused_by_group":refused_by_group}
    print(json.dumps({k:report[k] for k in ("candidate_array_files","admitted_files","enrolled_modes","admitted_groups","refused")}),flush=True)
    if not a.inventory_only:
        if a.chromium is None or a.harness is None:
            p.error("Paired replay requires both engines")
        exe,version,sha=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
        if sha!=base.CHROMIUM_SHA:
            raise ValueError("Wrong pinned Chromium")
        harness=a.harness.resolve(strict=True)
        base.verify_harness(str(harness))
        glob,old=compare.install_bridge(compare.exact_helpers(a.repo))
        witness='"notSameValue", "compareArray"'
        if glob["JAVASCRIPT"].count(witness)!=1:
            raise ValueError("Pinned assertion instrumentation no longer has a unique splice point")
        glob["JAVASCRIPT"]=glob["JAVASCRIPT"].replace(witness, witness+', "throws"')
        try:
            authored,guards=controls(exe,harness)
            actual=list(cb.replay(exe,harness,rows))
        finally:
            glob["JAVASCRIPT"]=old
        bypath=defaultdict(list)
        for row in actual:
            bypath[row["path"]].append(row)
        verified={name for name,rs in bypath.items() if sorted(r["mode"] for r in rs)==sorted(admitted[name]["modes"])
                  and all(r["zig"]==r["chromium"]=="match" for r in rs)}
        new=verified-before
        report.update(browser={"version":version,"sha256":sha},native_sha256=hashlib.sha256(harness.read_bytes()).hexdigest(),
                      helper_sha256=compare.HARNESS_SHA,attempted_modes=len(actual),counts=base.summary(actual),
                      verified_all_required_modes=len(verified),verified_ids=sorted(verified),
                      new_ids=sorted(new),unique_new_verified=len(new),overlap_not_verified=sorted((set(admitted)&before)-verified),
                      results=actual,authored_controls=authored,guard_controls=guards,
                      reference_is_admitted_pin=True,prior_verified_ids=len(before),
                      authored_controls_verified=sum(r["verified_control"] for r in authored))
        print(json.dumps({k:report[k] for k in ("counts","verified_all_required_modes","unique_new_verified")}),flush=True)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")


if __name__=="__main__":
    main()
