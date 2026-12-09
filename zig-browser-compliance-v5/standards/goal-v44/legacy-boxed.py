"""Exact pinned Test262 scripts for transaction-owned Number, Boolean and String boxes."""
import importlib.util
import json
import re
from pathlib import Path
import sys

HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("legacy_v43_dependencies",HERE.parent/"goal-v43/primitive-legacy.py")
legacy=importlib.util.module_from_spec(spec)
spec.loader.exec_module(legacy)
base=legacy.base
Refusal=base.Refusal
BaseClosed=base.Closed
CLASSES={"Number","Boolean","String"}
NATIVE_MEMBERS=base.STRING_METHODS | {"valueOf","toString"}
ALLOWED_KEY=re.compile(r"[A-Za-z_$][A-Za-z_$0-9]*|(?:0|[1-9][0-9]{0,4})")
DISALLOWED_KEY=base.HOST | set("""__defineGetter__ __defineSetter__ __lookupGetter__ __lookupSetter__ prototype
constructor __proto__ valueOf toString toLocaleString bind call apply then caller callee""".split())
SOURCE_LEX=base.LEX.pattern.replace(r"[+\-*/%<>&|^!~?:;(),.={}]",r"[+\-*/%<>&|^!~?:;(),.={}\[\]]")
if SOURCE_LEX==base.LEX.pattern:raise RuntimeError("lexer changed")
BOX_LEX=re.compile(SOURCE_LEX)


class Boxed(legacy.WithCallableGuards):
    new_classes=CLASSES
    binary=base.BINARY
    rhs_classes=CLASSES|{"Object"}
    def __init__(self,src,*args,**kwargs):
        previous=base.LEX
        try:
            base.LEX=BOX_LEX
            super().__init__(src,*args,**kwargs)
        finally:base.LEX=previous
        self.boxes=0

    def key(self, bracket=False):
        v=self.peek()
        if not v:raise Refusal("boxed_key_expected")
        kind=self.ts[self.i][0]
        if bracket:
            if kind not in ("number","string"):raise Refusal("boxed_dynamic_index")
        elif kind!="name":raise Refusal("boxed_dot_name_expected")
        v=v[1:-1] if kind=="string" else v
        if not ALLOWED_KEY.fullmatch(v) or v in DISALLOWED_KEY:
            raise Refusal("boxed_property_unapproved")
        self.i+=1
        return v

    def bracket_key(self,depth):
        return self.key(bracket=True)

    def postfix(self,value,depth):
        while True:
            if self.peek()=="." and self.peek(1) in NATIVE_MEMBERS and self.peek(2)=="(":
                if value=="function":raise Refusal("boxed_function_receiver")
                self.i+=2
                self.args(depth+1)
                self.tags.add("intrinsic-receiver")
                value="primitive"
            elif self.peek()=="." and self.peek(1)=="length" and value=="function":
                self.i+=2
                value="primitive"
            elif self.take("."):
                if value=="function":raise Refusal("boxed_function_receiver")
                self.key()
                value="property"
            elif self.take("["):
                if value=="function":raise Refusal("boxed_function_receiver")
                self.bracket_key(depth)
                self.need("]")
                value="property"
            else:break
        if self.peek()=="(":
            raise Refusal("boxed_dynamic_invocation")
        if self.peek() in ("++","--") and not self.newline():
            if value!="reference":raise Refusal("unsafe_update_target")
            if self.inductor is not None and self.peek(-1) in (self.inductor,")"):
                raise Refusal("loop_index_write")
            self.i+=1
            value="primitive"
        return value

    def atom(self,depth,allow_missing=False):
        if depth>28:raise Refusal("expression_depth")
        v=self.peek()
        if v=="new" or (v=="Object" and self.peek(1)=="("):
            self.cost[self.scopes[-1]]+=1
            if self.take("new"):
                kind=self.name()
                if kind not in self.new_classes:
                    raise Refusal("boxed_constructor_outside_scope")
                if self.peek()=="(":self.args(depth+1)
            else:
                self.need("Object")
                kind="Object"
                self.need("(");self.expr(depth+1);self.need(")")
            if kind in CLASSES|{"Object"}:
                self.boxes+=1
                self.tags.add("boxed-"+kind)
            return self.postfix("box",depth)
        if (self.negative!=None or allow_missing) and v not in base.VALUES and self.ts[self.i:self.i+1] and self.ts[self.i][0]=="name" and not self.bound(v):
            raise Refusal("boxed_unbound_reference")
        return super().atom(depth, allow_missing)

    def expr(self,depth=0,allow_missing=False):
        first=self.peek()
        origin=self.i
        v=self.atom(depth,allow_missing)
        if self.peek() in base.ASSIGN:
            if v not in ("reference","property") or (self.inductor is not None and first in (self.inductor,"(")):
                raise Refusal("unsafe_assignment_target")
            if v=="property" and (not self.bound(first) or self.ts[origin][0]!="name"):
                raise Refusal("boxed_write_root")
            self.i+=1
            self.expr(depth+1)
            return "primitive"
        while self.peek() in self.binary or self.peek()=="instanceof":
            operator=self.peek()
            self.i+=1
            if v=="function":raise Refusal("function_value_not_closed")
            if operator=="instanceof":
                if self.name() not in self.rhs_classes:
                    raise Refusal("boxed_instanceof_constructor_outside_scope")
                self.tags.add("boxed-instanceof")
            elif self.atom(depth)=="function":
                raise Refusal("function_value_not_closed")
            v="primitive"
        if self.take("?"):
            self.expr(depth+1);self.need(":");self.expr(depth+1)
            return "primitive"
        return v

    def program(self):
        # The same static restrictions as v43, with positive modern asserts or a
        # classic whole-test throw guard. Never count conditional throw calls.
        self.asserts+=1
        count,_=BaseClosed.program(self)
        if not self.boxes:raise Refusal("no_boxed_primitive_witness")
        if count==1 and not self.guards:raise Refusal("no_observable_boxed_check")
        active={""}; pending=[""]
        while pending:
            for f in self.edges[pending.pop()]:
                if f not in active:
                    active.add(f);pending.append(f)
        if not self.guard_scopes <= active:raise Refusal("unreachable_callable_guard")
        return count-1,sorted(self.tags)


class MixedBoxed(Boxed):
    """Also allow bounded arrays and plain own data records around boxed values."""
    new_classes=CLASSES|{"Array","Object"}
    binary=base.BINARY|{"in"}
    rhs_classes=Boxed.rhs_classes|{"Array"}

    def __init__(self,*args):
        super().__init__(*args)
        self.terms=0

    def bracket_key(self,depth):
        if self.peek()=="new" and self.peek(1) in {"Boolean","Number"}:
            # Numeric and Boolean box coercion cannot reach a forbidden prototype key.
            self.i+=2
            if self.peek()=="(":self.args(depth+1)
            self.boxes+=1
            self.tags.add("boxed-index-coercion")
        elif self.inductor is not None and self.peek()==self.inductor:
            self.i+=1
        else:
            return self.key(bracket=True)

    def atom(self,depth,allow_missing=False):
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
                if value=="[" and self.take(","):continue
                if value=="{":
                    self.key(False) if self.ts[self.i][0]=="name" else self.key(True)
                    self.need(":")
                self.expr(depth+1)
                if self.take(end):break
                self.need(",")
            self.tags.add("boxed-with-aggregate-literal")
            return self.postfix("aggregate",depth)
        if (value,self.peek(1),self.peek(2)) in (("Array",".","isArray"),("Object",".","hasOwn")):
            self.cost[self.scopes[-1]]+=1
            self.i+=3
            self.need("(")
            self.expr(depth+1)
            if value=="Object":
                self.need(",")
                self.key(True)
            self.need(")")
            return self.postfix("primitive",depth)
        return super().atom(depth,allow_missing)


CONTROLS = {
    "truthiness-and-identity": (
        "var b=new Boolean(false); assert(Boolean(b)); assert(b!==false); assert(b==false); assert(b instanceof Boolean); assert.sameValue(b.valueOf(),false);", 5),
    "number-coercion-and-negative-zero": (
        "var n=new Number(-0); assert.sameValue(n.valueOf(),-0); assert.sameValue(String(n),'0'); assert.sameValue(new Number(3)+new Number(4),7); assert.sameValue(new Number(3)*new String('4'),12);", 4),
    "string-index-and-code-unit-length": (
        "var s=new String('ab'); assert.sameValue(s.length,2); assert.sameValue(s[0],'a'); assert.sameValue(s.valueOf(),'ab'); assert.sameValue(s.toString(),'ab'); assert(s instanceof String);", 5),
    "object-brand-and-separate-identity": (
        "var a=Object(5); var b=Object(5); assert(a instanceof Number); assert(a!==b); assert.sameValue(a.valueOf(),5); assert(Object(a)===a);", 4),
    "boxed-own-data-property": (
        "var a=new Boolean(false); a.note=2; assert.sameValue(a.note,2); assert.sameValue(a.valueOf(),false);", 2),
}
v43_controls=legacy.controls


def paired_controls(exe,harness,helper):
    checked=v43_controls(exe,harness,helper)
    rows=[]
    for k,(src,n) in CONTROLS.items():
        observed,_=Boxed(src,extra_asserts=True).program()
        if observed!=n:raise ValueError("authored assert count mismatch")
        for mode in ("strict","non_strict"):
            rows.append(dict(id=f"authored-boxed-{k}#{mode}",mode=mode,source=src,expectation={"assertions":n}))
    for row,ref in zip(rows,legacy.browser(exe,rows,helper),strict=True):
        observed=base.run_native(harness,row)
        checked.append(dict(id=row["id"],native=observed,chromium=ref,
                           zig_status=base.status(observed,row["expectation"],True),
                           chromium_status=base.status(ref,row["expectation"],False) if ref["entered"] else "not_executed"))
    return checked


class IntrinsicBoxed(MixedBoxed):
    def atom(self,depth,allow_missing=False):
        cls=self.peek()
        if cls in CLASSES and [self.peek(i) for i in (1,2,3,5,6,7)]==[".","prototype",".",".","call","("] and self.peek(4) in ("valueOf","toString"):
            self.cost[self.scopes[-1]]+=1
            self.i+=7
            self.args(depth+1)
            self.tags.add("boxed-intrinsic-method-call")
            return self.postfix("primitive",depth)
        return super().atom(depth,allow_missing)


def classify(raw,direct_helpers=False,callable_guards=False):
    if not re.search(rb"\b(?:new\s+(?:Number|Boolean|String)\b|Object\s*\()",raw):
        raise Refusal("no_boxed_primitive_candidate")
    klass=base.Closed
    try:
        base.Closed=IntrinsicBoxed if callable_guards else (MixedBoxed if direct_helpers else Boxed)
        src,expected,modes,tags=base.classify(raw,extra_asserts=True)
    finally:base.Closed=klass
    if not isinstance(expected,dict):raise Refusal("boxed_negatives_outside_scope")
    return src,expected,modes,tags


if __name__=="__main__":
    if "--data-aggregates" in sys.argv:
        sys.argv[sys.argv.index("--data-aggregates")]="--direct-helpers"
    if "--intrinsic-calls" in sys.argv:
        sys.argv[sys.argv.index("--intrinsic-calls")]="--callable-guards"
    legacy.classify=classify
    legacy.controls=paired_controls
    legacy.main()
    output=Path(sys.argv[sys.argv.index("--output")+1])
    report=json.loads(output.read_bytes())
    report["classified_profile"]="Closed transaction-owned boxed primitives: exact complete upstream bodies, classic all required modes, pinned harness and reference; no prototype mutation, callbacks, includes or negatives"
    output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
