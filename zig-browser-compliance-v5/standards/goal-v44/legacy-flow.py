"""Exact pinned legacy control-flow assertions, with a closed switch/try scope."""
import importlib.util
import json
from pathlib import Path
import re
import sys

HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("legacy_v43_dependencies",HERE.parent/"goal-v43/primitive-legacy.py")
legacy=importlib.util.module_from_spec(spec);spec.loader.exec_module(legacy)
base=legacy.base
Refusal=base.Refusal
BaseClosed=base.Closed
ERRORS={"Error","TypeError","RangeError","ReferenceError","SyntaxError","URIError","EvalError"}
FLOW_PROTECTED={"switch","case","default","break","try","catch","finally","throw","new"}|ERRORS


class Flow(legacy.WithCallableGuards):
    def __init__(self,*args,**kwargs):
        super().__init__(*args,**kwargs)
        self.switch_depth=0
        self.try_depth=0
        self.flow_witness=False

    def declare_name(self,*,parameter=False):
        if self.peek() in FLOW_PROTECTED:raise Refusal("flow_protected_binding")
        return super().declare_name(parameter=parameter)

    def statement(self,top,depth):
        if depth>24:raise Refusal("statement_depth")
        if self.take("switch"):
            self.cost[self.scopes[-1]]+=1
            self.need("(");self.expr();self.need(")");self.need("{")
            self.switch_depth+=1
            self.flow_witness=True
            self.locals.append(set())
            saw_default=False
            self.control_depth+=1
            n=0
            while self.peek() in ("case","default"):
                n+=1
                if n>32:raise Refusal("switch_clause_limit")
                if self.take("case"):self.expr()
                else:
                    self.need("default")
                    if saw_default:raise Refusal("duplicate_switch_default")
                    saw_default=True
                self.need(":")
                while self.peek() not in ("case","default","}",""):
                    self.statement(False,depth+1)
            self.need("}")
            self.control_depth-=1;self.locals.pop();self.switch_depth-=1
            self.tags.add("closed-switch")
            return
        if self.take("break"):
            if not self.switch_depth or self.inductor is not None:
                raise Refusal("unproved_break_target")
            self.semicolon()
            self.cost[self.scopes[-1]]+=1
            return
        if self.take("try"):
            self.cost[self.scopes[-1]]+=1
            self.flow_witness=True
            self.try_depth+=1
            self.control_depth+=1
            self.block(depth)
            self.try_depth-=1
            seen=False
            if self.take("catch"):
                seen=True
                self.locals.append(set())
                if self.take("("):
                    self.declare_name();self.need(")")
                self.block(depth)
                self.locals.pop()
            if self.take("finally"):
                seen=True
                self.block(depth)
            if not seen:raise Refusal("try_without_handler")
            self.control_depth-=1
            self.tags.add("closed-try")
            return
        if self.peek()=="throw" and self.peek(1)!="new" and self.try_depth:
            self.i+=1
            if self.newline():raise Refusal("legacy_throw_line_break")
            self.expr()
            self.semicolon()
            return
        return super().statement(top,depth)

    def block(self,depth):
        if self.peek()!="{":raise Refusal("expected_flow_block")
        self.statement(False,depth+1)

    def program(self):
        result=super().program()
        if not self.flow_witness:raise Refusal("no_flow_witness")
        return result


INT=re.compile(r"(?:0|[1-9][0-9]{0,5})")


class ConstantLoops(Flow):
    def __init__(self,*args,**kwargs):
        super().__init__(*args,**kwargs)
        self.constant_loop_depth=0

    def false_condition(self):
        self.need("(")
        left=self.peek()
        if left in {"false","0","null","undefined","NaN","''",'""'} and self.peek(1)==")":
            self.i+=1
        elif INT.fullmatch(left) and INT.fullmatch(self.peek(2)):
            op=self.peek(1)
            a,b=int(left),int(self.peek(2))
            cmp={"===":a==b,"==":a==b,"!==":a!=b,"!=":a!=b,"<":a<b,">":a>b,"<=":a<=b,">=":a>=b}
            if op not in cmp or cmp[op]:raise Refusal("loop_not_provably_false")
            self.i+=3
        else:raise Refusal("loop_not_provably_false")
        self.need(")")

    def statement(self,top,depth):
        if depth>24:raise Refusal("statement_depth")
        if self.peek() in ("do","while"):
            self.cost[self.scopes[-1]]+=1
            do=self.take("do")
            if not do:
                self.need("while");self.false_condition()
            self.flow_witness=True
            self.constant_loop_depth+=1
            self.control_depth+=1
            self.statement(False,depth+1)
            self.control_depth-=1
            self.constant_loop_depth-=1
            if do:
                self.need("while");self.false_condition();self.semicolon()
            self.tags.add("provably-zero-or-once-loop")
            return
        if self.constant_loop_depth and self.peek() in ("break","continue"):
            self.i+=1
            self.semicolon()
            self.cost[self.scopes[-1]]+=1
            return
        if self.peek()=="var" and len(self.scopes)==1:
            self.i+=1
            self.cost[self.scopes[-1]]+=1
            while True:
                self.locals[0].add(self.declare_name())
                if self.take("="):self.expr()
                if not self.take(","):break
            self.semicolon()
            return
        return super().statement(top,depth)


def classify(raw,direct_helpers=False,*_):
    if b"Test262Error" not in raw or not re.search(rb"\b(?:switch\s*\(|try\s*\{|while\s*\(|do\s*\{)",raw):
        raise Refusal("no_closed_control_flow_candidate")
    original=base.Closed
    try:
        base.Closed=ConstantLoops if direct_helpers else Flow
        source,expectation,modes,tags=base.classify(raw,extra_asserts=True)
    finally:base.Closed=original
    if not isinstance(expectation,dict):raise Refusal("legacy_negative")
    return source,expectation,modes,tags


if __name__=="__main__":
    if "--constant-loops" in sys.argv:
        sys.argv[sys.argv.index("--constant-loops")]="--direct-helpers"
    legacy.classify=classify
    legacy.main()
    out=Path(sys.argv[sys.argv.index("--output")+1])
    d=json.loads(out.read_bytes())
    d["classified_profile"]="Exact closed switch/try legacy guarded Test262Error, all metadata-required classic modes; no external helpers or dynamic functions"
    out.write_text(json.dumps(d,indent=2,sort_keys=True)+"\n")
