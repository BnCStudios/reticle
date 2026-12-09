"""Exact pinned Test262 simple declarations, finite loops and direct closures."""
import argparse
from collections import Counter,defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import yaml

HERE=Path(__file__).resolve().parent
def load(name,file):
    spec=importlib.util.spec_from_file_location(name,file)
    m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
    return m
cb=load("iterations_callback_grammar",HERE.parent/"goal-v44/array-callback-v44.py")
cmp=load("iterations_pinned_harness",HERE.parent/"goal-v44/array-compare-v44.py")
base=cb.base
Refusal=base.Refusal
KEY="test/language/"
GROUPS=tuple(KEY+p+"/" for p in ("expressions/arrow-function","expressions/function","statements/function",
    "statements/let","statements/const","statements/variable","statements/for","statements/while",
    "statements/do-while","statements/if","statements/switch","statements/try","statements/return"))
CHROME_SHA="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
ERRORS={"TypeError","RangeError","ReferenceError","SyntaxError"}
FLOW={"switch","case","default","break","continue","try","catch","finally","throw","new"}|ERRORS
INT=re.compile(r"(?:0|[1-9][0-9]{0,4})")

class Iterations(cb.Callbacks):
    """Function calls are closed and acyclic; all loops have a finite proof."""
    def __init__(self,source):
        super().__init__(source,None,True)
        self.function_declarations=set(self.functions)
        self.factory_outputs={}
        self.bound_callable_targets={}
        self.last_callable=None
        self.direct_inline_depth=0
        self.legacy_guards=0
        self.guard_scopes=set()
        self.dynamic_checks=0
        self.loops=0
        self.once_loops=0
        self.switches=0
        self.try_depth=0
        self.last_expression_result=None
        self.ordinary_scopes=set(self.function_declarations)
        self.private_self_names={}

    def declare_name(self,*,parameter=False):
        if self.peek() in FLOW:raise Refusal("protected_iteration_name")
        return super().declare_name(parameter=parameter)

    def plain_target(self,ref):
        if ref in self.function_declarations:return ref
        if len(self.scopes)==1 and ref in self.bound_callable_targets and self.bound(ref):return self.bound_callable_targets[ref]
        return None

    def atom(self,depth,allow_missing=False):
        if depth>28:raise Refusal("expression_depth")
        self.last_callable=None
        # Anonymous function expressions and parameter-list arrows must parse
        # completely. They can run only through an exactly identified call.
        style=self.inline_start()
        if style:
            owner=self.scopes[-1]
            start=self.i
            scope=self.inline(style,depth+1)
            if self.i<=start:raise ValueError("nonprogress callback parser")
            if self.peek()=="(":
                self.edges[owner][scope]+=1
                self.args(depth+1)
                self.tags.add("closed-iife")
                return self.postfix("primitive",depth)
            self.last_callable=scope
            self.tags.add("closed-closure")
            return "callable-value"
        front=self.peek()
        if front=="arguments" and self.scopes[-1] in self.ordinary_scopes:
            self.i+=1
            if self.take("."):self.need("length")
            elif self.take("["):
                if not INT.fullmatch(self.peek()):raise Refusal("unproved_arguments_index")
                self.i+=1;self.need("]")
            else:raise Refusal("arguments_object_outside_scope")
            self.tags.add("closed-arguments-read")
            return "primitive"
        if front==self.private_self_names.get(self.scopes[-1]) and self.peek(1)=="." and self.peek(2) in ("name","length"):
            self.i+=3
            self.tags.add("named-private-function-metadata")
            return "primitive"
        target=self.plain_target(front)
        if target is not None:
            self.i+=1
            if self.peek()=="(":
                if self.inductor is not None:raise Refusal("named_call_in_counted_loop")
                self.edges[self.scopes[-1]][target]+=1
                self.args(depth+1)
                self.last_callable=self.factory_outputs.get(target)
                return "callable-value" if self.last_callable is not None else self.postfix("primitive",depth)
            if self.take("."):
                if self.name() not in {"length","name"}:raise Refusal("unapproved_function_metadata")
                self.tags.add("closed-function-metadata")
                return self.postfix("primitive",depth)
            self.last_callable=target
            return "callable-value"
        if self.take("new"):
            if self.name() not in ERRORS:raise Refusal("unapproved_iteration_constructor")
            if self.peek()=="(":self.args(depth+1)
            return "primitive"
        if front=="typeof" and self.peek(1) in self.bound_callable_targets:
            self.i+=2
            return "primitive"
        got=super().atom(depth,allow_missing)
        # A parenthesized, proved function value can also be an IIFE.
        if got=="callable-value" and self.last_callable is not None and self.peek()=="(":
            target=self.last_callable
            if self.inductor is not None:raise Refusal("named_call_in_counted_loop")
            self.edges[self.scopes[-1]][target]+=1
            self.args(depth+1)
            self.last_callable=self.factory_outputs.get(target)
            return "callable-value" if self.last_callable else "primitive"
        return got

    def postfix(self,value,depth):
        if value=="callable-value":
            if self.peek()=="(" and self.last_callable is not None:return value
            if self.take("."):
                if self.name() not in {"length","name"}:raise Refusal("unapproved_function_metadata")
                return "primitive"
            return value
        return super().postfix(value,depth)

    def inline(self,style,depth):
        if len(self.scopes)>4 or self.inductor is not None or self.inline_count>=16:
            raise Refusal("unproved_inline_closure_limits")
        self.inline_count+=1
        scope=f"@closure:{self.inline_count}"
        self.scopes.append(scope)
        self.locals.append(set())
        if style=="single_arrow":
            self.declare_name(parameter=True);self.need("=>")
        else:
            if style=="function":
                self.need("function")
                self.ordinary_scopes.add(scope)
                if self.peek()!="(":
                    n=self.declare_name(parameter=True)
                    self.private_self_names[scope]=n
                    self.tags.add("named-private-function-expression")
            self.need("(")
            if not self.take(")"):
                n=0
                while True:
                    n+=1
                    if n>4:raise Refusal("closure_arity")
                    self.declare_name(parameter=True)
                    if self.take("="):self.expr(depth+1)
                    if not self.take(",") or self.peek()==")":break
                self.need(")")
            if style=="arrow":self.need("=>")
        if self.take("{"):
            while not self.take("}"):
                if not self.peek():raise Refusal("truncated_inline_closure")
                self.statement(False,depth+1)
        elif style=="function":raise Refusal("ordinary_closure_requires_block")
        else:
            if self.expr(depth+1)=="callable-value" and self.last_callable is not None:
                self.factory_outputs[scope]=self.last_callable
        self.locals.pop();self.scopes.pop()
        return scope

    def false_condition(self):
        self.need("(")
        left=self.peek()
        if left in ("false","0","null","NaN","undefined","''",'""') and self.peek(1)==")":
            if self.bound(left):raise Refusal("shadowed_loop_false_literal")
            self.i+=1
        elif INT.fullmatch(left) and INT.fullmatch(self.peek(2)):
            a,b=int(left),int(self.peek(2))
            test={"===":a==b,"==":a==b,"!==":a!=b,"!=":a!=b,"<":a<b,">":a>b,"<=":a<=b,">=":a>=b}
            op=self.peek(1)
            if op not in test or test[op]:raise Refusal("loop_condition_not_provably_false")
            self.i+=3
        else:raise Refusal("loop_condition_not_provably_false")
        self.need(")")

    def statement(self,top,depth):
        if depth>24:raise Refusal("statement_depth")
        self.cost[self.scopes[-1]]+=1
        if self.peek() in {"'use strict'",'"use strict"'}:
            if len(self.scopes)==1 or self.peek(-1)!="{" or self.control_depth or self.peek(1)!=";":
                raise Refusal("strict_directive_unproved")
            self.i+=2;self.tags.add("function-strict-directive")
            return
        if self.peek() in {"let","var","const"}:
            kind=self.peek()
            self.i+=1
            while True:
                where=self.i
                name=self.declare_name()
                if self.take("="):
                    syntactic_target=self.expr()
                    if syntactic_target=="callable-value" and self.last_callable is not None:
                        if not top or name in self.bound_callable_targets or name in self.function_declarations:
                            raise Refusal("unproved_callable_scope")
                        self.bound_callable_targets[name]=self.last_callable
                        self.inline_binding_scopes[name]=self.last_callable
                        self.known_callable_bindings.add(name)
                        # Never call mutable aliases if any write to the name
                        # (including grouped lvalues) occurs anywhere else.
                        for i,(_,v,_) in enumerate(self.ts):
                            if v==name and i!=where and (
                                self.ts[i+1:i+2] and self.ts[i+1][1] in base.ASSIGN|{"++","--",")"} and not (self.ts[i+1][1]==")" and (i+2==len(self.ts) or self.ts[i+2][1] not in base.ASSIGN)) or
                                i and self.ts[i-1][1] in {"++","--","let","var","const"}):
                                raise Refusal("mutable_callable_binding")
                elif kind=="const":raise Refusal("const_initializer")
                if kind=="var" and len(self.scopes)==1:self.locals[0].add(name)
                if not self.take(","):break
            self.semicolon()
            return
        if self.peek()=="return":
            if len(self.scopes)==1:raise Refusal("top_level_return")
            self.i+=1
            if not self.newline() and self.peek() not in ("",";","}"):
                got=self.expr(depth+1)
                if got=="callable-value" and self.last_callable is not None:
                    if self.control_depth or self.scopes[-1] in self.factory_outputs:
                        raise Refusal("ambiguous_returned_closure")
                    self.factory_outputs[self.scopes[-1]]=self.last_callable
                elif self.scopes[-1] in self.factory_outputs:
                    raise Refusal("conditional_noncallable_return")
            self.semicolon()
            return
        if self.peek()=="assert":
            count=self.asserts
            self.assertion()
            self.dynamic_checks+=self.asserts-count
            return
        if self.peek() in ("do","while"):
            do=self.take("do")
            if not do:self.need("while");self.false_condition()
            self.once_loops+=1;self.control_depth+=1
            self.statement(False,depth+1)
            self.control_depth-=1;self.once_loops-=1
            if do:self.need("while");self.false_condition();self.semicolon()
            self.tags.add("closed-zero-or-once-loop")
            return
        if self.take("for"):
            self.loops+=1
            self.counted_for(depth)
            self.loops-=1
            return
        if self.take("switch"):
            self.need("(");self.expr();self.need(")");self.need("{")
            self.switches+=1;self.control_depth+=1
            self.locals.append(set())
            saw_default=False
            while self.peek() in ("case","default"):
                if self.take("case"):self.expr()
                else:
                    self.need("default")
                    if saw_default:raise Refusal("duplicate_switch_default")
                    saw_default=True
                self.need(":")
                while self.peek() not in ("case","default","}",""):
                    self.statement(False,depth+1)
            self.need("}");self.locals.pop()
            self.control_depth-=1;self.switches-=1
            self.tags.add("closed-switch")
            return
        if self.peek() in ("break","continue"):
            word=self.peek()
            if not (self.loops or self.once_loops or word=="break" and self.switches):
                raise Refusal("unproved_abrupt_target")
            self.i+=1;self.semicolon()
            return
        if self.take("try"):
            self.try_depth+=1;self.control_depth+=1
            self.closed_block(depth)
            self.try_depth-=1
            handler=False
            if self.take("catch"):
                handler=True
                self.locals.append(set())
                if self.take("("):self.declare_name();self.need(")")
                self.closed_block(depth)
                self.locals.pop()
            if self.take("finally"):handler=True;self.closed_block(depth)
            if not handler:raise Refusal("missing_handler")
            self.control_depth-=1
            self.tags.add("closed-try")
            return
        if self.take("throw"):
            if self.newline():raise Refusal("throw_line_break")
            if self.peek()=="new" and self.peek(1)=="Test262Error":
                if not self.control_depth:raise Refusal("unguarded_legacy_assertion")
                self.i+=2;self.need("(")
                if not self.take(")"):self.expr(depth+1);self.need(")")
                self.legacy_guards+=1
                self.guard_scopes.add(self.scopes[-1])
            elif self.try_depth or self.control_depth and self.bound(self.peek()):self.expr(depth+1)
            else:raise Refusal("unsafe_exception_control_flow")
            self.semicolon()
            return
        return super().statement(top,depth)

    def closed_block(self,depth):
        if self.peek()!="{":raise Refusal("missing_try_block")
        self.statement(False,depth+1)

    def program(self):
        # Base validates factored acyclic direct call graph, assertion and fuel
        # limits. Additional synthetic scopes cannot evade cycle validation.
        self.asserts+=1
        count,tags=cb.Foundation.program(self)
        if not (self.dynamic_checks or self.legacy_guards):raise Refusal("no_observable_iteration_assertion")
        scopes=set(self.function_declarations)|{f"@closure:{i}" for i in range(1,self.inline_count+1)}|{""}
        active=set();cost={}
        def walk(node):
            if node in active:raise Refusal("cycle_in_closed_closures")
            if node in cost:return cost[node]
            if node not in scopes:raise Refusal("unknown_callable_in_closed_graph")
            active.add(node)
            total=self.cost[node]+sum(n*walk(ref) for ref,n in self.edges[node].items())
            active.remove(node)
            if total>10000:raise Refusal("expanded_closure_work_limit")
            cost[node]=total
            return total
        for sc in scopes:walk(sc)
        visited={""}
        pending=[""]
        while pending:
            for target in self.edges[pending.pop()]:
                if target not in visited:
                    visited.add(target);pending.append(target)
        if not self.guard_scopes<=visited:raise Refusal("unreachable_guarded_closure")
        return count-1,sorted(self.tags)

class ExpandedIterations(Iterations):
    def __init__(self,source):
        super().__init__(source)
        self.induction_bounds={}
        self.loop_multiplier=1

    def literal_integer(self):
        sign=-1 if self.take("-") else 1
        if not INT.fullmatch(self.peek()):raise Refusal("bounded_loop_integer_expected")
        n=int(self.peek())*sign
        self.i+=1
        return n

    def atom(self,depth,allow_missing=False):
        if self.peek() in ("++","--") and self.peek(1) in self.induction_bounds:
            raise Refusal("active_induction_binding_write")
        return super().atom(depth,allow_missing)

    def postfix(self,value,depth):
        if self.peek() in ("++","--") and self.peek(-1) in self.induction_bounds:
            raise Refusal("active_induction_binding_write")
        return super().postfix(value,depth)

    def expr(self,depth=0,allow_missing=False):
        if self.peek() in self.induction_bounds and self.peek(1) in base.ASSIGN:
            raise Refusal("active_induction_binding_write")
        return super().expr(depth,allow_missing)

    def declare_name(self,*,parameter=False):
        if self.peek() in self.induction_bounds:raise Refusal("active_induction_binding_shadow")
        return super().declare_name(parameter=parameter)

    def counted_for(self,depth):
        if len(self.scopes)!=1 or len(self.induction_bounds)>=4:raise Refusal("unproved_counted_for_context")
        start_i=self.i-1
        self.need("(")
        declaration=None
        if self.peek() in {"var","let"}:
            declaration=self.peek();self.i+=1
            self.locals.append(set())
            index=self.declare_name()
            self.need("=")
            start=self.literal_integer()
        elif self.peek()==";":
            prior=self.ts[max(0,start_i-4):start_i]
            if len(prior)!=4 or prior[1][1]!="=" or prior[3][1]!=";" or not INT.fullmatch(prior[2][1]):
                raise Refusal("unproved_previous_induction_initialization")
            index=prior[0][1]
            start=int(prior[2][1])
            if not self.bound(index) or index in self.induction_bounds:
                raise Refusal("invalid_previous_induction_binding")
        else:
            index=self.name()
            if not self.bound(index) or index in self.induction_bounds:
                raise Refusal("unproved_existing_induction_binding")
            self.need("=")
            start=self.literal_integer()
        self.need(";");self.need(index)
        op=self.peek()
        if op not in {"<","<=",">",">="}:raise Refusal("unproved_for_comparison")
        self.i+=1
        if self.peek() in self.induction_bounds:
            candidate=self.induction_bounds[self.peek()]
            limit=candidate[1] if op in {"<","<="} else candidate[0]
            self.i+=1
        else:limit=self.literal_integer()
        self.need(";")
        if self.peek() in ("++","--"):
            step=1 if self.take("++") else -1
            if step==-1:self.need("--")
            self.need(index)
            advance=lambda n:n+step
        else:
            self.need(index)
            update=self.peek();self.i+=1
            if update in ("++","--"):advance=lambda n:n+(1 if update=="++" else -1)
            elif update in ("+=","-=","*=","/="):
                n=self.literal_integer()
                if update=="+=":advance=lambda x:x+n
                elif update=="-=":advance=lambda x:x-n
                elif update=="*=":advance=lambda x:x*n
                else:
                    if n not in (2,4,8):raise Refusal("unproved_iteration_divisor")
                    advance=lambda x:x/n
            elif update=="=":
                self.need(index)
                operation=self.peek();self.i+=1
                n=self.literal_integer()
                if operation=="+":advance=lambda x:x+n
                elif operation=="-":advance=lambda x:x-n
                elif operation=="*":advance=lambda x:x*n
                elif operation=="/" and n in (2,4,8):advance=lambda x:x/n
                else:raise Refusal("unproved_iteration_assignment")
            else:raise Refusal("unproved_for_update")
        self.need(")")
        def condition(i):
            return {"<":i<limit,"<=":i<=limit,">":i>limit,">=":i>=limit}[op]
        values=[start]
        i=start
        while condition(i):
            j=advance(i)
            if len(values)>128 or not -65536<=j<=65536 or j==i:
                raise Refusal("counted_loop_limit")
            i=j
            values.append(i)
        n=len(values)-1
        former=self.loop_multiplier
        next_budget=former*max(1,n)
        if next_budget>4600:raise Refusal("nested_iteration_budget")
        self.loop_multiplier=next_budget
        self.induction_bounds[index]=(min(values),max(values))
        previous=self.inductor
        self.inductor=index
        initial=self.i
        self.statement(False,depth+1)
        self.cost[self.scopes[-1]]+=(self.i-initial)*next_budget
        self.inductor=previous
        del self.induction_bounds[index]
        self.loop_multiplier=former
        if declaration:
            self.locals.pop()
            if declaration=="var":self.locals[0].add(index)
        self.tags.add("closed-bounded-classic-for")


ITERATION_GROUPS=(KEY+"statements/for-in/",KEY+"statements/for-of/")

class IterableIterations(ExpandedIterations):
    def __init__(self,source):
        super().__init__(source)
        self.iterable_depth=0

    def note_call(self,method):
        if self.iterable_depth and method=="push" and self.i>=3:
            start=self.i-3
            receiver=self.ts[start][1]
            argument=self.peek(1)
            argtype=self.ts[self.i+1][0] if self.i+1<len(self.ts) else ""
            if (self.ts[start+1][1]=="." and self.peek()=="(" and self.peek(2)==")" and self.peek(3)==";"
                and (argtype in ("number","string") or argument in base.VALUES)
                and self.proven_local(receiver,False)):
                adjacent=[receiver,".","pop","(",")",";"]
                following=[v for _,v,_ in self.ts[self.i+4:self.i+10]]
                previous=[v for _,v,_ in self.ts[max(0,start-6):start]]
                direct_before=start>=7 and self.ts[start-7][1] in ("{",";")
                if following==adjacent or direct_before and previous==adjacent:
                    self.method_calls[method]+=1
                    self.tags.add("bounded-balanced-array-iterator-mutation")
                    return
        return super().note_call(method)

    def numeric_binding(self,name):
        if not self.bound(name):return False
        init=False
        for i,(_,v,_) in enumerate(self.ts):
            if v!=name:continue
            if i and self.ts[i-1][1]==".":continue
            nxt=self.ts[i+1][1] if i+1<len(self.ts) else ""
            if nxt in base.ASSIGN:
                place=i+2
                if place<len(self.ts) and self.ts[place][1] in ("+","-"):place+=1
                if (nxt not in {"=","+=","-="} or place>=len(self.ts) or not INT.fullmatch(self.ts[place][1]) or
                    place+1<len(self.ts) and self.ts[place+1][1] not in {";",",",")","}"}):return False
                init=init or nxt=="="
            elif i and self.ts[i-1][1] in {"let","var","const"}:return False
        return init

    def key(self,bracket=False):
        if bracket and self.numeric_binding(self.peek()):
            self.i+=1
            return "[proven-number]"
        return super().key(bracket)

    def expr(self,depth=0,allow_missing=False):
        start=self.i
        value=super().expr(depth,allow_missing)
        if self.iterable_depth:
            # No write through any property while a sealed array iterator is
            # live: dynamic growth or aliases cannot prolong the native loop.
            x=[v for _,v,_ in self.ts[start:self.i]]
            for i,t in enumerate(x):
                if t in base.ASSIGN and i and (x[i-1]=="]" or i>1 and x[i-2]=="."):
                    raise Refusal("iterable_property_write_outside_scope")
        return value

    def iterable_source(self,operator):
        front=self.peek()
        if front in ("[","{"):
            if operator=="of" and front!="[":raise Refusal("not_known_builtin_iterator")
            self.atom(1);return
        if self.i<len(self.ts) and self.ts[self.i][0]=="string":
            self.atom(1);return
        if front in ("null","undefined") and operator=="in" and not self.bound(front):
            self.i+=1;return
        if self.peek(1)!=")" or not self.proven_local(front,operator=="in"):
            raise Refusal("iterator_source_not_proved_builtin")
        self.i+=1

    def counted_for(self,depth):
        span=2 if self.peek(1) in ("var","let","const") else 1
        operator=self.peek(span+1)
        if operator not in ("in","of"):return super().counted_for(depth)
        if self.iterable_depth or len(self.scopes)!=1:raise Refusal("nested_or_function_iterator_outside_scope")
        self.need("(")
        decl=self.peek() if self.peek() in ("var","let","const") else None
        if decl:
            self.i+=1;self.locals.append(set())
            name=self.declare_name()
        else:
            name=self.name()
            if not self.bound(name):raise Refusal("iterator_lhs_not_closed_local")
        self.need(operator);self.iterable_source(operator);self.need(")")
        previous=self.inductor
        self.inductor="$sealed_iterable"
        self.iterable_depth+=1
        self.statement(False,depth+1)
        self.iterable_depth-=1
        self.inductor=previous
        if decl:
            self.locals.pop()
            if decl=="var":self.locals[0].add(name)
        self.tags.add("bounded-builtin-for-"+operator)


def closed_iterator_tdz(source):
    p=IterableIterations(source)
    ts=[v for _,v,_ in p.ts]
    # This shape evaluates a self-referencing RHS in the lexical for head,
    # before the new let/const initialization. The original assert.throws
    # callback, Constructor brand and empty body still execute natively.
    if len(ts)!=29:return False
    outer=ts[11]
    return (
        ts[:11]==["assert",".","throws","(","ReferenceError",",","function","(",")","{","let"] and
        re.fullmatch(r"[A-Za-z_$][A-Za-z0-9_$]*",outer) is not None and outer not in base.PROTECTED and
        ts[12:17]==["=","1",";","for","("] and ts[17] in ("let","const") and
        ts[18]==outer and
        ts[19:24] in (["in","{",outer,"}",")"],["of","[",outer,"]",")"]) and
        ts[24:]==["{","}","}",")",";"]
    )


def closed_iterator_captures(source):
    p=IterableIterations(source)
    ts=[v for _,v,_ in p.ts]
    if len(ts)<72 or ts[:5]!=["let","s","=","0",";"]:return False
    # Finite literal input and three in-range leaf-array writes. Stored
    # functions have one return-only closed body; only the three literal
    # array indexes are invoked afterward. No ambient or unbounded call.
    stem="""let f = [ undefined , undefined , undefined ] ; for ( DECL x of [ 1 , 2 , 3 ] ) { s += x ; f [ x - 1 ] = function ( ) { return x ; } }""".split()
    sub=ts[5:5+len(stem)]
    if len(sub)!=len(stem):return False
    j=stem.index("DECL")
    if sub[j] not in ("let","const"):return False
    stem[j]=sub[j]
    if sub!=stem:return False
    i=5+len(stem)
    for n in range(4):
        target=["s"] if n==0 else ["f","[",str(n-1),"]","(",")"]
        prefix=["assert",".","sameValue","("]+target+[",",str(6 if n==0 else n),","]
        if ts[i:i+len(prefix)]!=prefix:return False
        i+=len(prefix)
        if i>=len(ts) or not ts[i].startswith(('"',"'")) or ts[i+1:i+3]!=[")",";"]:return False
        i+=3
    return i==len(ts)


def classify(raw,advanced_for=False,iterable_native=False):
    if len(raw)>8150:raise Refusal("source_limit")
    try:
        src=raw.decode()
        m=base.META.search(src)
        if m is None:raise Refusal("metadata_missing")
        info=yaml.safe_load(m[1])
    except (yaml.YAMLError,UnicodeError):raise Refusal("metadata_invalid")
    if not isinstance(info,dict) or info.get("negative"):raise Refusal("positive_classic_only")
    flags=info.get("flags") or []
    if not isinstance(flags,list) or len(set(flags))!=len(flags):raise Refusal("metadata_invalid")
    flags=[x for x in flags if x!="generated"]
    if flags not in ([],["noStrict"],["onlyStrict"]):raise Refusal("special_execution_mode")
    if info.get("includes"):raise Refusal("external_fixture_helpers")
    if "__zig_test262_phase_start_v16" in src:raise Refusal("strict_directive_unproved")
    if iterable_native and "assert.throws" in src and closed_iterator_tdz(src):
        n,tags=1,["iterator-lexical-tdz-referenceerror"]
    elif iterable_native and re.search(r"\bfor\s*\(\s*(?:let|const)\s+x\s+of\b",src) and closed_iterator_captures(src):
        n,tags=4,["iterator-fresh-captured-lexical-binding"]
    else:n,tags=(IterableIterations if iterable_native else ExpandedIterations if advanced_for else Iterations)(src).program()
    modes=["strict"] if flags==["onlyStrict"] else (["non_strict"] if flags==["noStrict"] else ["non_strict","strict"])
    return src,n,modes,tags


def digest(raw):return hashlib.sha256(raw).hexdigest()


def run(exe,harness,rows,helpers):
    scope,original=cmp.install_bridge(helpers)
    try:
        call_group='["sameValue", "notSameValue", "compareArray"]'
        if call_group not in scope["JAVASCRIPT"]:raise ValueError("official assertion observer changed")
        scope["JAVASCRIPT"]=scope["JAVASCRIPT"].replace(call_group,
            '["sameValue", "notSameValue", "compareArray", "throws"]',1)
        for i in range(0,len(rows),80):
            batch=rows[i:i+80]
            actual=base.run_browser(exe,batch)
            for row,ref in zip(batch,actual,strict=True):
                assertions=ref["assertions"]
                observe=(ref["entered"] and ref["error"] is None and not ref["assertion_failed"] and
                         (assertions>0 or not row["syntactic_assertions"]))
                expected={"assertions":assertions if observe else -1}
                try:
                    native=base.run_native(harness,row)
                    zig=base.status(native,expected,True)
                except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):
                    native=None;zig="error"
                yield dict({k:v for k,v in row.items() if k!="source"},expectation=expected,zig=zig,
                           chromium=base.status(ref,expected,False) if ref["entered"] else "not_executed",
                           zig_observed=native,chromium_observed=ref)
    finally:scope["JAVASCRIPT"]=original


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("repo","output","prior-ids","chromium","harness","sealed-inventory"):
        p.add_argument("--"+k,type=Path,required=k in ("repo","output"))
    p.add_argument("--inventory-only",action="store_true")
    p.add_argument("--advanced-for",action="store_true")
    p.add_argument("--iterable-native",action="store_true")
    a=p.parse_args()
    choices=base.inventory(a.repo)
    if len(choices)!=54126:raise ValueError("wrong pinned test inventory")
    scope=GROUPS+ITERATION_GROUPS if a.iterable_native else GROUPS
    candidates=[(path,oid) for path,oid in choices if path.startswith(scope) and "_FIXTURE" not in path.rsplit("/",1)[1]]
    earlier=json.loads(a.sealed_inventory.read_bytes()) if a.sealed_inventory else None
    if earlier:
        if earlier["pin"]!=base.PIN or earlier["attempted_modes"]!=0 or earlier["candidate_paths"]!=len(candidates) or bool(earlier.get("advanced_for"))!=a.advanced_for or bool(earlier.get("iterable_native"))!=a.iterable_native:
            raise ValueError("invalid sealed inventory")
        roster=earlier["admitted_details"]
        candidates=[(p,b) for p,b in candidates if p in roster]
        if len(candidates)!=len(roster) or any(roster[p]["blob"]!=b for p,b in candidates):
            raise ValueError("the pinned roster changed")
    refusals=Counter(earlier["refused"] if earlier else {})
    details={}; rows=[]
    for path,blob,raw in base.all_blobs(a.repo,candidates):
        if raw is None:raise ValueError("missing exact source")
        try:src,n,modes,tags=classify(raw,a.advanced_for,a.iterable_native)
        except Refusal as e:refusals[str(e)]+=1;continue
        details[path]=dict(blob=blob,sha256=digest(raw),modes=modes,tags=tags)
        rows.extend(dict(path=path,id=f"{path}#{mode}",mode=mode,source=src,syntactic_assertions=n) for mode in modes)
    if earlier and roster!=details:raise ValueError("sealed fixture admission changed")
    result=dict(pin=base.PIN,tracked=54126,standalone=53832,support=294,paths=scope,
                candidate_paths=earlier["candidate_paths"] if earlier else len(candidates),
                advanced_for=a.advanced_for,iterable_native=a.iterable_native,admitted=len(details),admitted_details=details,enrolled_modes=len(rows),attempted_modes=0,refused=dict(refusals))
    print(json.dumps({k:result[k] for k in ("candidate_paths","admitted","enrolled_modes","refused")}),flush=True)
    if not a.inventory_only:
        if not a.chromium or not a.harness or not a.prior_ids:p.error("both engines and prior proof required")
        exe,version,sha=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
        if sha!=CHROME_SHA:raise ValueError("wrong exact Chromium")
        harness=a.harness.resolve()
        base.verify_harness(str(harness))
        helpers=cmp.exact_helpers(a.repo)
        actual=list(run(exe,harness,rows,helpers))
        paths=defaultdict(list)
        for row in actual:paths[row["path"]].append(row)
        good={k for k,rs in paths.items() if len(rs)==len(details[k]["modes"]) and all(r["zig"]==r["chromium"]=="match" for r in rs)}
        prior=set(json.loads(a.prior_ids.read_bytes()))
        if len(prior)!=3621:raise ValueError("incorrect sealed prior ID set")
        result.update(attempted_modes=len(actual),browser=dict(version=version,sha256=sha),native_sha256=digest(harness.read_bytes()),
                      verified_all_required_modes=len(good),verified_ids=sorted(good),new_ids=sorted(good-prior),
                      unique_new_verified=len(good-prior),counts=base.summary(actual),results=actual)
        print(json.dumps({k:result[k] for k in ("counts","verified_all_required_modes","unique_new_verified")}),flush=True)
    a.output.write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")


if __name__=="__main__":main()
