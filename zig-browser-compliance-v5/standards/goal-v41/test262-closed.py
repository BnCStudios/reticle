"""Run only complete, structurally closed pinned Test262 script files."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import yaml

ROOT = next(p for p in Path(__file__).resolve().parents
            if (p/"zig-browser-compliance-v5/standards/wide_js.py").is_file())
sys.path.insert(0, str(ROOT/"zig-browser-compliance-v5/standards"))
from wide_js import META, PIN, PURE_CALLS, PURE_CONSTANTS, PURE_MEMBERS, RESERVED, all_blobs, inventory
from test262_modes_v16 import run_browser, run_native, status, verify_harness
from chromium_test262 import chromium_identity

CHROMIUM_VERSION="158.0.8127.107"
CHROMIUM_SHA="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
KEYWORDS = set("""var let const if else function return typeof void true false null undefined
    debugger yield await for while do switch break continue case default in instanceof new
    try catch finally throw class import export enum implements interface package private protected public static super this with""".split())
HOST = set("""assert $DONOTEVALUATE eval Function window globalThis self parent top frames opener global
    name status event arguments document navigator performance console localStorage sessionStorage
    location history screen crypto fetch XMLHttpRequest URL WebSocket Worker postMessage Math Number
    String Boolean Object Array BigInt Symbol setTimeout setInterval constructor prototype __proto__""".split())
PROTECTED = RESERVED | KEYWORDS | HOST
MEMBERS = {**PURE_MEMBERS, "Math": PURE_MEMBERS["Math"] |
           {"sqrt","cbrt","clz32","imul","f16round","hypot","exp","expm1","log","log1p","log2","log10"}}
STRING_METHODS = {"includes","startsWith","endsWith","indexOf","lastIndexOf",
                  "slice","substring","trim","trimStart","trimEnd","toString"}
ASSIGN=set("= += -= *= /= %= **= <<= >>= >>>= &= ^= |= &&= ||= ??=".split())
BINARY=set("+ - * / % ** < <= > >= == != === !== & | ^ << >> >>> && || ??".split())
UNARY=set("+ - ! ~ typeof void".split())
VALUES=set("false true null undefined NaN Infinity".split())
NEWLINE=re.compile(r"[\r\n\u2028\u2029]")
LEX=re.compile(
    r"(?P<space>[\u0009\u000b\u000c\u0020\u00a0\u1680\u2000-\u200a\u202f\u205f\u3000\ufeff\r\n\u2028\u2029]+)|"
    r"(?P<comment>//[^\r\n\u2028\u2029]*|/\*[\s\S]*?\*/)|"
    r"""(?P<string>"(?:[^"\\\r\n]|\\(?:\r\n|[\s\S]))*"|'(?:[^'\\\r\n]|\\(?:\r\n|[\s\S]))*')|"""
    r"(?P<number>0[xXbBoO][A-Za-z0-9_]+|(?:[0-9][0-9_]*(?:\.[0-9_]*)?|\.[0-9_]+)(?:[eE][+-]?[0-9_]+)?n?)|"
    r"(?P<name>[A-Za-z_$][A-Za-z_$0-9]*)|"
    r"(?P<op>>>>=|<<=|>>=|&&=|\|\|=|\?\?=|\*\*=|===|!==|>>>|<<|>>|==|!=|<=|>=|\+\+|--|\*\*|&&|\|\||\?\?|[+\-*/%&|^]=|[+\-*/%<>&|^!~?:;(),.={}])"
)


class Refusal(ValueError):
    pass


class Closed:
    """A finite algebra: locals/primitives, direct acyclic calls, no object capability."""

    def __init__(self, src, negative=None, extra_asserts=False):
        self.ts = []
        pos = 0
        pending_newline = False
        while pos < len(src):
            m = LEX.match(src, pos)
            if not m:
                raise Refusal("unknown_token")
            if m.lastgroup in ("space","comment"):
                pending_newline |= bool(NEWLINE.search(m[0]))
            else:
                self.ts.append((m.lastgroup,m[0],pending_newline))
                pending_newline=False
                if len(self.ts)>1536:
                    raise Refusal("token_limit")
            pos=m.end()
        self.i = 0
        self.negative = negative
        self.extra_asserts = extra_asserts
        self.locals = [set()]
        self.functions = set()
        depth = 0
        for i,(_, val, _) in enumerate(self.ts):
            if val=="{":depth+=1
            elif val=="}":depth-=1
            elif val=="function" and depth==0 and i+1<len(self.ts) and self.ts[i+1][0]=="name":
                self.functions.add(self.ts[i+1][1])
        if len(self.functions)>16 or self.functions & PROTECTED:
            raise Refusal("unsafe_function_names")
        self.scopes = [""]
        self.edges=defaultdict(Counter)
        self.cost=Counter()
        self.asserts=0
        self.markers=0
        self.tags=set()
        self.control_depth=0
        self.open_known_names=set()
        self.inductor=None
        self.assertion_multiplier=1
        self.loop_control_depth=None

    def peek(self, offset=0):
        n=self.i+offset
        return self.ts[n][1] if n<len(self.ts) else ""

    def newline(self):
        return self.i<len(self.ts) and self.ts[self.i][2]

    def take(self,v):
        if self.peek()==v:
            self.i+=1; return True
        return False

    def need(self,v):
        if not self.take(v):
            raise Refusal("unsupported_shape")

    def name(self):
        if self.i==len(self.ts) or self.ts[self.i][0]!="name":
            raise Refusal("expected_identifier")
        n=self.peek(); self.i+=1; return n

    def semicolon(self):
        if self.take(";") or self.peek() in ("","}") or self.newline():
            return
        raise Refusal("unexpected_statement_boundary")

    def bound(self,n):
        return any(n in frame for frame in self.locals)

    def declare_name(self, *, parameter=False):
        n=self.name()
        if n in PROTECTED or n in self.functions or n.startswith("$") or n == self.inductor:
            raise Refusal("protected_binding")
        self.locals[-1].add(n)
        return n

    def args(self, depth):
        self.need("(")
        if self.take(")"):return
        self.expr(depth+1)
        while self.take(","):
            if self.peek()==")":break
            self.expr(depth+1)
        self.need(")")

    def postfix(self, value, depth):
        while self.take("."):
            member=self.name()
            if member=="length":
                if value=="function":
                    self.tags.add("function-metadata")
                elif value=="primitive" or value=="reference":
                    self.tags.add("string-property")
                else: raise Refusal("unsafe_receiver")
                value="primitive"
            elif value!="function" and member in STRING_METHODS:
                self.args(depth+1)
                self.tags.add("string-builtins")
                value="primitive"
            else:raise Refusal("unapproved_member")
        if self.peek() in ("++","--") and not self.newline():
            if value!="reference":raise Refusal("unsafe_update_target")
            if self.inductor is not None and self.peek(-1) in (self.inductor, ")"):
                raise Refusal("loop_index_write")
            self.i+=1
            self.tags.add("assignment-update")
            value="primitive"
        return value

    def atom(self, depth, allow_missing=False):
        if depth>28:raise Refusal("expression_depth")
        self.cost[self.scopes[-1]]+=1
        v=self.peek()
        if v in UNARY:
            self.i+=1
            result=self.atom(depth+1, v=="typeof")
            if result=="function" and v!="typeof":
                raise Refusal("function_value_not_closed")
            if v=="typeof":self.tags.add("typeof")
            return "primitive"
        if v in ("++","--"):
            self.i+=1
            n=self.name()
            if not self.bound(n) or n == self.inductor:raise Refusal("unsafe_update_target")
            self.tags.add("assignment-update")
            return "primitive"
        if self.take("("):
            hint=self.expr(depth+1, allow_missing=allow_missing)
            self.need(")")
            return self.postfix(hint,depth)
        if self.i==len(self.ts):raise Refusal("truncated_expression")
        kind=self.ts[self.i][0]
        if kind in ("number","string") or v in VALUES:
            self.i+=1
            if kind=="number" and v.endswith("n"):self.tags.add("bigint-primitive")
            return self.postfix("primitive",depth)
        if v in self.functions:
            self.i+=1
            if self.peek()=="(":
                if self.inductor is not None:raise Refusal("user_call_in_counted_loop")
                self.edges[self.scopes[-1]][v]+=1
                self.args(depth)
                self.tags.add("direct-function")
                return self.postfix("primitive",depth)
            if self.peek()=="." or allow_missing:
                return self.postfix("function",depth)
            raise Refusal("function_value_not_closed")
        if v in PURE_CALLS or v in MEMBERS:
            self.name()
            if self.take("."):
                member=self.name()
                if v=="Number" and member in PURE_CONSTANTS:
                    return self.postfix("primitive",depth)
                if member not in MEMBERS.get(v,set()):raise Refusal("unapproved_builtin")
            elif v not in PURE_CALLS:
                raise Refusal("unapproved_builtin")
            self.args(depth)
            self.tags.add("math" if v=="Math" else "primitive-builtins")
            return self.postfix("primitive",depth)
        if kind=="name" and self.bound(v):
            self.i+=1
            return self.postfix("reference",depth)
        # An unbound bare typeof never grants a value or callable. Refuse
        # every known host identifier and all continuations on this lane.
        if allow_missing and kind=="name" and v not in PROTECTED and not v.startswith("$"):
            self.i+=1
            if self.peek() in (".","(","++","--"):
                raise Refusal("unsafe_unresolved_reference")
            return "primitive"
        # Runtime-negative direct reads can use a bounded free identifier
        # (no host access, call, property lookup or assignment).
        if self.negative==["runtime","ReferenceError"] and kind=="name" and v not in PROTECTED and not v.startswith("$"):
            self.i+=1
            if self.peek() in (".","(","++","--"):
                raise Refusal("unsafe_unresolved_reference")
            return "primitive"
        raise Refusal("identifier_or_expression_outside_scope")

    def expr(self, depth=0, allow_missing=False):
        first=self.peek()
        base=self.atom(depth, allow_missing)
        if self.peek() in ASSIGN:
            if base!="reference" or (self.inductor is not None and first in (self.inductor,"(")):
                raise Refusal("unsafe_assignment_target")
            self.i+=1
            self.tags.add("assignment-update")
            self.expr(depth+1)
            return "primitive"
        while self.peek() in BINARY:
            self.i+=1
            if base=="function":raise Refusal("function_value_not_closed")
            if self.atom(depth)!="function":
                base="primitive"
            else:raise Refusal("function_value_not_closed")
        if self.take("?"):
            self.expr(depth+1)
            self.need(":")
            self.expr(depth+1)
            return "primitive"
        return base

    def function(self):
        if len(self.scopes)!=1 or self.control_depth!=0:raise Refusal("unsupported_function_scope")
        n=self.name()
        if n not in self.functions or n in self.open_known_names:raise Refusal("duplicate_or_nonlocal_function")
        self.open_known_names.add(n)
        self.scopes.append(n);self.locals.append(set())
        self.need("(")
        if not self.take(")"):
            while True:
                self.declare_name(parameter=True)
                if self.take("="):self.expr()
                if not self.take(","):break
                if self.peek()==")":break
            self.need(")")
        self.need("{")
        while not self.take("}"):
            if not self.peek():raise Refusal("truncated_function")
            self.statement(top=False, depth=1)
        self.locals.pop();self.scopes.pop()
        self.tags.add("direct-function")

    def assertion(self):
        self.need("assert")
        method="assert"
        if self.take("."):method=self.name()
        if method!="sameValue" and (not self.extra_asserts or method not in ("assert","notSameValue")):
            raise Refusal("unapproved_assertion")
        self.need("(")
        self.expr()
        if method in ("sameValue","notSameValue"):
            self.need(",");self.expr()
        if self.take(","):
            if self.peek()!=")":self.expr()
        self.need(")")
        self.asserts+=self.assertion_multiplier
        self.semicolon()

    def counted_for(self, depth):
        # Only an exact monotone induction over small decimal integers. The
        # body cannot write the index, recursively loop, return or call user
        # functions. No runtime-dependent iteration count or break/continue.
        if self.inductor is not None or self.negative or self.control_depth or len(self.scopes)!=1:
            raise Refusal("unproved_for_context")
        self.need("(")
        if not (self.take("var") or self.take("let")):raise Refusal("unproved_for_initializer")
        self.locals.append(set())
        index=self.declare_name()
        self.need("=")
        def literal():
            v=self.peek()
            if not re.fullmatch(r"(?:0|[1-9][0-9]{0,3})",v):
                raise Refusal("unproved_for_bound")
            self.i+=1
            return int(v)
        start=literal()
        self.need(";")
        self.need(index)
        op=self.peek()
        if op not in ("<","<=",">",">="):raise Refusal("unproved_for_comparison")
        self.i+=1
        limit=literal()
        self.need(";")
        increment="++" if op[0]=="<" else "--"
        if self.take(increment):
            self.need(index)
        else:
            self.need(index)
            self.need(increment)
        self.need(")")
        distance=limit-start if op[0]=="<" else start-limit
        count=max(0,distance+int(len(op)==2))
        if count>64:raise Refusal("counted_loop_limit")
        self.inductor=index;self.assertion_multiplier=count
        self.loop_control_depth=self.control_depth
        body_start=self.i
        self.statement(False,depth+1)
        work=(self.i-body_start)*max(count,1)
        self.cost[self.scopes[-1]]+=work
        self.inductor=None;self.assertion_multiplier=1;self.loop_control_depth=None
        self.locals.pop()
        self.tags.add("counted-for")

    def statement(self, top, depth):
        if depth>24:raise Refusal("statement_depth")
        self.cost[self.scopes[-1]]+=1
        v=self.peek()
        if self.take(";"):return
        if self.take("{"):
            self.locals.append(set())
            while not self.take("}"):
                if not self.peek():raise Refusal("truncated_block")
                self.statement(False,depth+1)
            self.locals.pop()
        elif v=="assert":
            if not top and (self.inductor is None or self.control_depth!=self.loop_control_depth):
                raise Refusal("conditional_or_function_assertion")
            self.assertion()
        elif v in ("var","let","const"):
            self.i+=1
            while True:
                self.declare_name()
                if self.take("="):self.expr()
                elif v=="const":
                    if not self.negative or self.negative[0]!="parse":raise Refusal("const_initializer")
                if not self.take(","):break
            self.semicolon()
        elif self.take("function"):
            if not top:raise Refusal("nested_function_unapproved")
            self.function()
        elif self.take("for"):
            self.counted_for(depth)
        elif self.take("if"):
            self.need("(");self.expr();self.need(")")
            self.control_depth+=1
            self.statement(False,depth+1)
            if self.take("else"):self.statement(False,depth+1)
            self.control_depth-=1
            self.tags.add("control-flow")
        elif self.take("return"):
            if len(self.scopes)==1:
                if self.negative!=["parse","SyntaxError"]:raise Refusal("return_without_function")
            if not self.newline() and self.peek() not in ("",";","}"):self.expr()
            self.semicolon()
        elif self.take("$DONOTEVALUATE"):
            if not top or not self.negative or self.negative[0]!="parse":
                raise Refusal("unexpected_negative_marker")
            self.need("(");self.need(")");self.semicolon();self.markers+=1
        else:
            self.expr()
            self.semicolon()

    def program(self):
        while self.peek():
            self.statement(True,0)
        if self.open_known_names!=self.functions:raise Refusal("function_inventory_disagrees")
        seen={}
        active=set()
        def cost(n):
            if n in active:raise Refusal("cyclic_direct_calls")
            if n in seen:return seen[n]
            active.add(n)
            total=self.cost[n]+sum(count*cost(dependency) for dependency,count in self.edges[n].items())
            active.remove(n)
            if total>10000:raise Refusal("expanded_work_limit")
            seen[n]=total
            return total
        for name in self.functions|{""}:cost(name)
        if self.negative:
            if self.asserts:raise Refusal("negative_before_assertion_count")
        elif not self.asserts:
            raise Refusal("no_observable_assertion")
        return self.asserts,sorted(self.tags)


def classify(raw, extra_asserts):
    if len(raw)>8150:raise Refusal("source_limit")
    try:
        src=raw.decode("utf-8")
        m=META.search(src)
        if m is None:raise Refusal("metadata_missing")
        meta=yaml.safe_load(m[1])
    except (yaml.YAMLError,UnicodeError):raise Refusal("metadata_invalid")
    if not isinstance(meta,dict):raise Refusal("metadata_invalid")
    if meta.get("includes"):raise Refusal("requires_external_harness")
    flags=meta.get("flags") or []
    if not isinstance(flags,list) or len(set(flags))!=len(flags):raise Refusal("metadata_invalid")
    # The pinned Test262 INTERPRETING.md marks generated as informational.
    # It changes neither the script goal nor the required strictness modes.
    flags=[flag for flag in flags if flag!="generated"]
    if flags not in ([],["onlyStrict"],["noStrict"]):raise Refusal("unsupported_test262_flags")
    if re.search(r"""["']use strict["']""",src) or "__zig_test262_phase_start_v16" in src:
        raise Refusal("directive_or_marker_unproved")
    negative=None
    if "negative" in meta:
        n=meta["negative"]
        candidate=[n.get("phase"),n.get("type")]
        if candidate not in (["parse","SyntaxError"],["runtime","ReferenceError"]):
            raise Refusal("expected_error_outside_scope")
        negative=candidate
    result=Closed(src,negative,extra_asserts).program()
    modes= ["strict"] if flags==["onlyStrict"] else (["non_strict"] if flags==["noStrict"] else ["non_strict","strict"])
    return src,(negative or {"assertions":result[0]}),modes,result[1]


def known_prior(wide, paths):
    p=json.loads(wide.read_bytes())
    if p["revision"]!=PIN or p["paired_matches"]!=399:raise ValueError("wrong fixed 399 baseline")
    ids={x["path"] for x in p["eligible_cases"] if x["zig"]==x["chromium"]=="match"}
    for report in paths:
        report=json.loads(report.read_bytes())
        if report.get("revision",report.get("test262_revision"))!=PIN:raise ValueError("wrong additional baseline pin")
        for row in report["cases"]:
            if row["status"]=="pass":
                ids.add(row.get("case",row.get("upstream_path",row.get("path"))))
    if None in ids:raise ValueError("unknown prior case shape")
    return ids


def summary(rows):
    return dict(attempted_file_modes=len(rows), verified_file_modes=sum(r["zig"]==r["chromium"]=="match" for r in rows),
                zig=dict(Counter(r["zig"] for r in rows)), chromium=dict(Counter(r["chromium"] for r in rows)))


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ("repo","harness","chromium","baseline","output"):
        p.add_argument("--"+arg,required=True,type=Path)
    p.add_argument("--additional-baseline",action="append",type=Path,default=[])
    p.add_argument("--extra-asserts",action="store_true")
    a=p.parse_args()
    prior=known_prior(a.baseline,a.additional_baseline)
    exe,version,sha=chromium_identity(a.chromium,CHROMIUM_VERSION)
    if sha!=CHROMIUM_SHA:raise ValueError("unpinned executable")
    harness=a.harness.resolve()
    verify_harness(str(harness))
    controls=[]
    if a.extra_asserts:
        smoke=[
            {"id":"assert:boolean-true","mode":"non_strict","source":"assert(true);","passes":True},
            {"id":"assert:truthy-is-not-true","mode":"strict","source":"assert(1);","passes":False},
            {"id":"notSameValue:signed-zero","mode":"non_strict","source":"assert.notSameValue(0,-0);","passes":True},
            {"id":"notSameValue:NaN","mode":"strict","source":"assert.notSameValue(NaN,NaN);","passes":False},
        ]
        for item, observed in zip(smoke,run_browser(exe,smoke),strict=True):
            actual=run_native(harness,item)
            expected_fail=not item["passes"]
            if (actual["assertion_failed"]!=expected_fail or observed["assertion_failed"]!=expected_fail
                    or actual["assertions"]!=1 or observed["assertions"]!=1
                    or actual["error_name"]!=("HostRejected" if expected_fail else None)
                    or observed["error"]!=("Error" if expected_fail else None)):
                raise ValueError("assertion control disagreed: "+item["id"])
            controls.append(dict(id=item["id"],native=actual,chromium=observed))
    choices=inventory(a.repo)
    assert len(choices)==54126
    if len(prior)!=433:raise ValueError("Expected the exact sealed 433-ID baseline union.")
    refused=Counter()
    enrolled=[]
    designs={}
    for path,oid,raw in all_blobs(a.repo,choices):
        if raw is None:raise ValueError("missing pinned source")
        if "_FIXTURE" in path.rsplit("/",1)[-1]:continue
        try:src,expect,modes,tags=classify(raw,a.extra_asserts)
        except Refusal as e:refused[str(e)]+=1;continue
        designs[path]=dict(sha256=hashlib.sha256(raw).hexdigest(),blob=oid,modes=modes,tags=tags)
        for mode in modes:
            enrolled.append(dict(path=path,id=f"{path}#{mode}",mode=mode,source=src,expectation=expect))
    print(json.dumps(dict(prior=len(prior),admitted_files=len(designs),modes=len(enrolled),refused=refused)),flush=True)
    actual=[]
    for i in range(0,len(enrolled),90):
        current=enrolled[i:i+90]
        try: browser=run_browser(exe,current)
        except (ValueError,RuntimeError,OSError,subprocess.SubprocessError):
            browser=[None]*len(current)
        for row,ref in zip(current,browser,strict=True):
            try:native=run_native(harness,row)
            except (ValueError,RuntimeError,OSError,subprocess.SubprocessError):native=None
            actual.append(dict({k:v for k,v in row.items() if k!="source"},
                zig=status(native,row["expectation"],True) if native else "error",
                chromium=status(ref,row["expectation"],False) if ref else "error",
                zig_observed=native,chromium_observed=ref))
    completed=defaultdict(list)
    for r in actual:completed[r["path"]].append(r)
    good={k for k,v in completed.items() if len(v)==len(designs[k]["modes"]) and all(x["zig"]==x["chromium"]=="match" for x in v)}
    new=good-prior
    group=lambda k:"/".join(k.split("/")[1:4])
    out=dict(scope="Closed whole-file lexical recognizer; metadata-required classic modes. Verified requires every required mode to agree in Zig and Chromium. No arbitrary scripts or count for out-of-scope negatives.",
             revision=PIN,browser=dict(version=version,sha256=sha),native_sha256=hashlib.sha256(harness.read_bytes()).hexdigest(),
             tracked=54126,standalone=53832,support=294,target=5384,earlier_unique_verified=len(prior),
             admitted=len(designs),refused=dict(refused),controls=controls,counts=summary(actual),verified_all_required_modes=len(good),
             unique_additions=len(new),combined_unique=len(prior|good),remaining_to_target=5384-len(prior|good),
             new_groups=dict(Counter(group(k) for k in new)),new_ids=sorted(new),verified_ids=sorted(good),
             admitted_details=designs,results=actual)
    a.output.write_text(json.dumps(out,indent=2,sort_keys=True)+"\n")
    print(json.dumps({k:out[k] for k in ("counts","earlier_unique_verified","admitted","verified_all_required_modes","unique_additions","combined_unique","remaining_to_target","new_groups")},indent=2))
if __name__=="__main__":
    main()
