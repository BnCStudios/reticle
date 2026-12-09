"""Whole-file exact pinned Test262 cohort for bounded native array builtins."""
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
STANDARDS=ROOT/"zig-browser-compliance-v5/standards"
spec=importlib.util.spec_from_file_location("v42_array_dependencies",STANDARDS/"goal-v42/test262-aggregates.py")
v42=importlib.util.module_from_spec(spec)
spec.loader.exec_module(v42)
base=v42.base
Refusal=base.Refusal
FOUNDATION=base.Closed
METHODS=set("push pop shift unshift reverse indexOf lastIndexOf includes at join slice concat fill copyWithin".split())
RETURNS_ARRAY={"reverse","slice","concat","fill","copyWithin"}
BORROWABLE={"at","indexOf","lastIndexOf","includes","slice","join"}
NUMERIC_LITERAL=re.compile(r"(?:0|[1-9][0-9]{0,2})")
BOUNDED_DECIMAL=re.compile(r"[+-]?(?:[0-9]{1,3}(?:\.[0-9]{0,3})?|\.[0-9]{1,3})(?:[eE][+-]?[0-9]{1,2})?")


class Arrays(v42.Aggregates):
    """No callbacks, accessors, prototype writes, host calls, arbitrary aliases/call."""

    def __init__(self, source, negative=None, extra_asserts=False):
        super().__init__(source,negative,extra_asserts)
        self.method_calls=Counter()

    def note_call(self,method):
        self.method_calls[method]+=1
        if method in {"push","unshift","concat"} and self.inductor is not None:
            raise Refusal("capacity_growing_array_call_in_loop")
        if method=="concat" and self.method_calls[method]>4:
            raise Refusal("concat_growth_bound")

    @staticmethod
    def bounded_length(value):
        if value in {"true","false","null","undefined","NaN"}:
            return True
        if len(value)>1 and value[0] in {chr(34),chr(39)} and value[-1]==value[0]:
            value=value[1:-1]
        return bool(BOUNDED_DECIMAL.fullmatch(value)) and abs(float(value))<=128

    def closed_length_at(self, start, terminators):
        if start>=len(self.ts):
            return False
        rhs=self.ts[start][1]
        if rhs in {"+","-"}:
            if start+1>=len(self.ts) or self.ts[start+1][0]!="number":
                return False
            start+=1
            rhs+=self.ts[start][1]
        after=self.ts[start+1][1] if start+1<len(self.ts) else ""
        return after in terminators and self.bounded_length(rhs)

    def literal_end(self,at,allow_record):
        if at>=len(self.ts):
            return None
        token=self.ts[at][1]
        if token not in {"[","{"}:
            if [t[1] for t in self.ts[at:at+3]] in (["new","Array","("],["Array",".","of"]):
                at+=2 if token=="new" else 3
            elif [t[1] for t in self.ts[at:at+2]]==["Array","("]:
                at+=1
            else:
                return None
            if at>=len(self.ts) or self.ts[at][1]!="(":
                return None
        elif token=="{" and not allow_record:
            return None
        opening={"[":"]","{":"}","(":")"}
        stack=[]
        for pos in range(at,len(self.ts)):
            kind,v,_=self.ts[pos]
            if kind!="op":
                continue
            if v in opening:
                stack.append(opening[v])
            elif v in opening.values():
                if not stack or stack.pop()!=v:
                    return None
                if not stack:
                    return pos+1
        return None

    def proven_local(self,name,allow_record):
        if not self.bound(name):
            return False
        assigned=False
        for i,(kind,value,_) in enumerate(self.ts):
            if kind!="name" or value!=name:
                continue
            previous=self.ts[i-1][1] if i else ""
            after=self.ts[i+1][1] if i+1<len(self.ts) else ""
            if previous==".":
                continue
            if previous in {"++","--"} or after in {"++","--"}:
                return False
            if after in base.ASSIGN:
                end=self.literal_end(i+2,allow_record)
                if after!="=" or end is None or (end<len(self.ts) and self.ts[end][1] not in {";",",","}"}):
                    return False
                assigned=True
            elif previous in {"var","let","const"}:
                return False
        return assigned

    def key(self, bracket=False):
        key=super().key(bracket)
        if key in METHODS:
            raise Refusal("array_method_property_rebinding")
        if key.isascii() and key.isdecimal() and int(key)>128:
            raise Refusal("array_own_index_above_small_bound")
        return key

    def args_limited(self, depth, constructor=False, limit=32):
        self.need("(")
        first,last=self.i,self.i
        n=0
        if not self.take(")"):
            while True:
                count_start=self.i
                self.expr(depth+1)
                n+=1
                if n==1:
                    first,last=count_start,self.i
                if n>limit:
                    raise Refusal("array_argument_capacity")
                if self.take(")"):
                    break
                self.need(",")
                if self.take(")"):
                    break
        if constructor and n==1:
            cells=self.ts[first:last]
            if len(cells)!=1:
                raise Refusal("array_length_not_closed")
            kind,value,_=cells[0]
            if kind=="number":
                if not NUMERIC_LITERAL.fullmatch(value) or int(value)>128:
                    raise Refusal("array_length_outside_small_bound")
            elif kind!="string" and value not in {"true","false","null","undefined"}:
                raise Refusal("array_length_not_closed")

    def atom(self, depth, allow_missing=False):
        if depth>28:
            raise Refusal("expression_depth")
        if self.peek()=="typeof" and self.peek(1)=="Array":
            return FOUNDATION.atom(self,depth,allow_missing)
        if self.peek()=="new" and self.peek(1)=="Array":
            self.i+=2
            self.cost[self.scopes[-1]]+=1
            self.args_limited(depth,constructor=True)
            self.tags.add("array-native-constructor")
            return self.postfix("array-object",depth)
        if self.peek()=="Array":
            if self.peek(1)=="(":
                self.i+=1
                self.cost[self.scopes[-1]]+=1
                self.args_limited(depth,constructor=True)
                self.tags.add("array-native-constructor")
                return self.postfix("array-object",depth)
            if (self.peek(1),self.peek(2))==(".","of"):
                self.i+=3
                self.cost[self.scopes[-1]]+=1
                if self.peek()=="." and self.peek(1) in {"name","length"}:
                    self.i+=2
                    self.tags.add("array-native-static-metadata")
                    return self.postfix("primitive",depth)
                if self.peek()!="(" and allow_missing:
                    self.tags.add("array-native-static-typeof")
                    return "function"
                self.args_limited(depth)
                self.tags.add("array-native-of")
                return self.postfix("array-object",depth)
            if self.peek(1)=="." and self.peek(2) in {"length","name"}:
                self.i+=3
                self.tags.add("array-native-constructor-metadata")
                return self.postfix("primitive",depth)
            if allow_missing and self.peek(1)!=".":
                self.i+=1
                self.tags.add("array-native-constructor-typeof")
                return "function"
            if (self.peek(1),self.peek(2),self.peek(3))==(".","prototype",".") and self.peek(4) in METHODS:
                method=self.peek(4)
                self.i+=5
                self.cost[self.scopes[-1]]+=1
                if self.peek()=="." and self.peek(1) in {"name","length"}:
                    self.i+=2
                    self.tags.update({"array-native-prototype-metadata","array-native-"+method})
                    return self.postfix("primitive",depth)
                if self.peek()=="." and self.peek(1)=="call":
                    # Bound generic length/call semantics are excluded; a
                    # literal array is the only proven branded call receiver.
                    self.i+=2
                    self.need("(")
                    raw_receiver=self.peek()
                    literal=self.literal_end(self.i,method in BORROWABLE)
                    if literal is not None and literal<len(self.ts) and self.ts[literal][1] in {",",")"}:
                        if self.atom(depth+1) not in {"aggregate","array-object"} or self.i!=literal:
                            raise Refusal("unproved_branded_prototype_call")
                    elif self.peek(1) in {",",")"} and self.proven_local(raw_receiver,method in BORROWABLE):
                        self.i+=1
                    else:
                        raise Refusal("unproved_branded_prototype_call")
                    self.note_call(method)
                    n=0
                    while self.take(",") and self.peek()!=")":
                        self.expr(depth+1)
                        n+=1
                        if n>(4 if method=="concat" else 32):
                            raise Refusal("array_argument_capacity")
                    self.need(")")
                    self.tags.update({"array-native-prototype-call","array-native-"+method})
                    return self.postfix("array-object" if method in RETURNS_ARRAY else "primitive",depth)
                if not allow_missing:
                    raise Refusal("array_method_value_outside_typeof")
                self.tags.update({"array-native-prototype-typeof","array-native-"+method})
                return "function"
        return super().atom(depth,allow_missing)

    def postfix(self, value, depth):
        while True:
            if self.peek()=="." and self.peek(1) in METHODS and self.peek(2)=="(":
                if value not in {"reference","property","aggregate","array-object","primitive"}:
                    raise Refusal("unproved_array_method_receiver")
                method=self.peek(1)
                self.i+=2
                self.note_call(method)
                self.args_limited(depth,limit=4 if method=="concat" else 32)
                self.tags.add("array-native-"+method)
                value="array-object" if method in RETURNS_ARRAY else "primitive"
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

    def expr(self, depth=0, allow_missing=False):
        # Match the existing bounded record/array grammar, but do not permit
        # writes to length unless a literal, small nonnegative integer.
        start=self.i
        result=super().expr(depth,allow_missing)
        for at in range(start,self.i-1):
            operator=self.ts[at][1]
            if operator not in base.ASSIGN or at==0:
                continue
            previous=self.ts[at-1][1]
            key=(self.ts[at-2][1].strip("\"'") if previous=="]" and at>=2 else previous)
            if key=="length":
                if operator!="=" or not self.closed_length_at(at+1, {"", ";", ")", "]", "}", ","}):
                    raise Refusal("array_length_write_not_closed")
        return result

    def program(self):
        # Bounded own-data array-like lengths are required even when a
        # plain record reaches native borrowed methods.
        for i,(kind,v,_) in enumerate(self.ts[:-2]):
            if kind in {"name","string"} and v.strip(chr(34)+chr(39))=="length" and self.ts[i+1][1]==":":
                if not self.closed_length_at(i+2,{",","}"}):
                    raise Refusal("array_like_length_not_closed")
        count,tags=FOUNDATION.program(self)
        if not any(t.startswith("array-native-") for t in tags):
            raise Refusal("no_native_array_witness")
        return count,tags


def classify(raw):
    klass=base.Closed
    try:
        base.Closed=Arrays
        source,expectation,modes,tags=base.classify(raw,extra_asserts=True)
    finally:
        base.Closed=klass
    if not isinstance(expectation,dict):
        raise Refusal("array_negative_outside_scope")
    return source,expectation,modes,tags


def prior_union(goal41, goal42):
    p=json.loads(goal41.read_bytes())
    q=json.loads(goal42.read_bytes())
    if p["pin"]!=base.PIN or q["pin"]!=base.PIN:
        raise ValueError("Unexpected pin in prior coverage")
    previous={x for group in p["segments"].values() for x in group}
    if len(previous)!=838:
        raise ValueError("Wrong v41 prior union")
    for lane in q["lanes"]:
        previous.update(lane["files"])
    if len(previous)!=868 or q["verified"]!=868:
        raise ValueError("Wrong v42 prior union")
    return previous


def replay(browser, harness, inputs):
    yield from v42.replay(browser,harness,inputs)


CONTROLS={
    "append-remove-and-alias": ("var a=[1]; var same=a; assert.sameValue(a.push(2,3),3); assert.sameValue(same.pop(),3); assert.sameValue(same.length,2);",3,True),
    "holes-differ-between-searches": ("var a=[,NaN]; assert.sameValue(a.indexOf(undefined),-1); assert.sameValue(a.includes(undefined),true); assert.sameValue(a.includes(NaN),true); assert.sameValue(a.lastIndexOf(NaN),-1);",4,True),
    "at-relative-index": ("var a=[1,,3]; assert.sameValue(a.at(-1),3); assert.sameValue(a.at(-2),undefined); assert.sameValue(a.at(100),undefined);",3,True),
    "copy-then-traverse": ("var a=[1,,3]; var q=a.slice(1).concat([7]); assert.sameValue(q.length,3); assert.sameValue(0 in q,false); assert.sameValue(q.join(':'),':3:7');",3,True),
    "borrowed-own-record": ("var a={0:5,2:6,length:3}; assert.sameValue(Array.prototype.indexOf.call(a,6),2); assert.sameValue(Array.prototype.lastIndexOf.call(a,5),0);",2,True),
    "intentional-assertion-failure": ("var a=[1]; a.push(2); assert.sameValue(a.length,3);",1,False),
}


def controls(browser,harness):
    rows=[]
    desirables={}
    for label,(source,count,passes) in CONTROLS.items():
        n,_=Arrays(source,extra_asserts=True).program()
        if n!=count:
            raise ValueError("Bad authored array assertion count: "+label)
        desirables[label]=passes
        for mode in ("strict","non_strict"):
            rows.append(dict(path=label,id=f"authored:{label}#{mode}",mode=mode,source=source,expectation={"assertions":count}))
    result=list(replay(browser,harness,rows))
    for row in result:
        expected=desirables[row["path"]]
        if expected:
            verified=row["zig"]==row["chromium"]=="match"
        else:
            native,chrome=row["zig_observed"],row["chromium_observed"]
            errors=(native.get("assertion_failed"),chrome.get("assertion_failed")) if native and chrome else None
            counts=(native.get("assertions"),chrome.get("assertions")) if native and chrome else None
            verified=errors==(True,True) and counts==(row["expectation"]["assertions"],)*2
        row.update(expected_pass=expected,control_verified=verified)
    return result


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("repo","output","chromium","harness","prior-v41","prior-v42"):
        p.add_argument("--"+key,type=Path,required=key in {"repo","output"})
    p.add_argument("--inventory-only",action="store_true")
    a=p.parse_args()
    if not a.inventory_only and any(getattr(a,x) is None for x in ("chromium","harness","prior_v41","prior_v42")):
        p.error("paired runs require exact native/Chromium engines and both previous union artifacts")
    choices=base.inventory(a.repo)
    if len(choices)!=54126:
        raise ValueError("Wrong pinned corpus count")
    chosen=[(name,blob) for name,blob in choices if name.startswith("test/built-ins/Array/") and "_FIXTURE" not in name.rsplit("/",1)[-1]]
    rows=[]; designs={}; refused=Counter(); groups=Counter()
    for path,oid,raw in base.all_blobs(a.repo,chosen):
        if raw is None:
            raise ValueError("Missing original blob")
        try:
            source,expect,modes,tags=classify(raw)
        except Refusal as exc:
            refused[str(exc)]+=1
            continue
        groups["/".join(path.split("/")[3:-1])]+=1
        designs[path]={"sha256":hashlib.sha256(raw).hexdigest(),"blob":oid,"modes":modes,"tags":tags}
        for mode in modes:
            rows.append({"path":path,"id":f"{path}#{mode}","mode":mode,"source":source,"expectation":expect})
    out={"schema":1,"pin":base.PIN,"revision":base.PIN,
         "scope":"Exact unchanged standalone Test262 scripts from built-ins/Array selected by a closed grammar, with no callbacks, external harness, arbitrary host, prototype mutation or getters. Paired passes require every metadata-mandated mode and exact observed assertion count.",
         "tracked":54126,"standalone":53832,"support":294,
         "inventory_array_files":len(chosen),"admitted_files":len(designs),"enrolled_modes":len(rows),
         "admitted_details":designs,"refused":dict(refused),"admitted_groups":dict(groups)}
    print(json.dumps({k:out[k] for k in ("admitted_files","enrolled_modes","admitted_groups","refused")}),flush=True)
    if not a.inventory_only:
        prior=prior_union(a.prior_v41,a.prior_v42)
        chrome,version,sha=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
        if sha!=base.CHROMIUM_SHA:
            raise ValueError("Wrong pinned Chromium binary")
        harness=a.harness.resolve(strict=True)
        base.verify_harness(str(harness))
        smoke=controls(chrome,harness)
        actual=list(replay(chrome,harness,rows))
        by_path=defaultdict(list)
        for r in actual:
            by_path[r["path"]].append(r)
        verified={path for path,rs in by_path.items() if sorted(r["mode"] for r in rs)==sorted(designs[path]["modes"])
                  and all(r["zig"]==r["chromium"]=="match" for r in rs)}
        new=verified-prior
        out.update(browser={"version":version,"sha256":sha},native_sha256=hashlib.sha256(harness.read_bytes()).hexdigest(),
                   attempted_modes=len(actual),counts=base.summary(actual),verified_ids=sorted(verified),
                   verified_all_required_modes=len(verified),new_ids=sorted(new),unique_new_verified=len(new),
                   overlap_not_verified=sorted((set(designs)&prior)-verified),
                   authored_controls=smoke,authored_verified=sum(r["control_verified"] for r in smoke),results=actual)
        print(json.dumps({k:out[k] for k in ("attempted_modes","counts","verified_all_required_modes","unique_new_verified")}),flush=True)
    a.output.write_text(json.dumps(out,indent=2,sort_keys=True)+"\n")


if __name__=="__main__":
    main()
