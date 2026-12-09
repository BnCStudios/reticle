"""Exact closed parameter binder, concise method and Array/String spread replays."""
import argparse
from collections import Counter,defaultdict
import importlib.util
import json
from pathlib import Path
import re
import yaml
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("formal_dstr_base",HERE/"iterations-destructuring.py")
dstr=importlib.util.module_from_spec(spec);spec.loader.exec_module(dstr)
it=dstr.substrate
base=it.base
cmp=dstr.cmp
Refusal=base.Refusal
IDENT=re.compile(r"[A-Za-z_$][A-Za-z0-9_$]*\Z")
FEATURES={"destructuring-binding","rest-parameters","default-parameters","arrow-function","object-rest"}
LEXICAL_WITNESS=re.compile(rb"\.\.|\bfunction\b|=>|\b[A-Za-z_$][\w$]*\s*\(")


class Formal(dstr.Destructure):
    def __init__(self,src,includes):
        super().__init__(src,includes)
        self.methods={}
        self.formal_witness=0
        self.formal_pattern_witness=0
        self.spread_witness=0
        self.method_witness=0

    def inline_start(self):
        v=self.peek()
        if v=="(":
            end=self.match_end()
            if end is not None and end<len(self.ts) and self.ts[end][1]=="=>":return "arrow"
        return super().inline_start()

    def parameters(self):
        self.need("(")
        if self.take(")"):return
        for n in range(32):
            rest=self.rest()
            if self.peek() in ("[","{"):
                self.pattern("formal")
                self.formal_witness+=1
                self.formal_pattern_witness+=1
                self.tags.add("pinned-patterned-formal")
            else:self.declare_name(parameter=True)
            if rest:
                self.formal_witness+=1
                self.tags.add("pinned-rest-formal")
                self.need(")");return
            if self.take("="):
                self.expr()
                self.formal_witness+=1
                self.tags.add("pinned-default-formal")
            if self.take(")"):return
            self.need(",")
            if self.take(")"):return
        raise Refusal("formal_capacity")

    def function(self):
        if len(self.scopes)!=1 or self.control_depth!=0:
            raise Refusal("unsupported_function_scope")
        n=self.name()
        if n not in self.functions or n in self.open_known_names:raise Refusal("duplicate_or_nonlocal_function")
        self.open_known_names.add(n)
        self.scopes.append(n);self.locals.append(set())
        self.ordinary_scopes.add(n)
        self.parameters()
        self.body(1)
        self.locals.pop();self.scopes.pop()
        self.tags.add("direct-function")

    def body(self,depth):
        self.need("{")
        while not self.take("}"):
            if not self.peek():raise Refusal("truncated_formal_body")
            self.statement(False,depth+1)

    def inline(self,style,depth):
        if len(self.scopes)>4 or self.inductor is not None or self.inline_count>=16:
            raise Refusal("unproved_inline_closure_limits")
        self.inline_count+=1
        scope=f"@closure:{self.inline_count}"
        self.scopes.append(scope);self.locals.append(set())
        if style=="single_arrow":self.declare_name(parameter=True);self.need("=>")
        else:
            if style=="function":
                self.need("function");self.ordinary_scopes.add(scope)
                if self.peek()!="(":self.private_self_names[scope]=self.declare_name(parameter=True)
            self.parameters()
            if style=="arrow":self.need("=>")
        if self.peek()=="{":self.body(depth)
        elif style=="function":raise Refusal("ordinary_closure_requires_block")
        else:
            if self.expr(depth+1)=="callable-value" and self.last_callable is not None:
                self.factory_outputs[scope]=self.last_callable
        self.locals.pop();self.scopes.pop()
        return scope

    def read_spread_value(self,depth,closing):
        lead=self.peek()
        if lead=="[" or self.i<len(self.ts) and self.ts[self.i][0]=="string":
            self.atom(depth+1)
        elif self.peek(1) in (",",closing) and self.proven_local(lead,False):
            self.i+=1
        else:raise Refusal("spread_iterable_not_proved_ordinary_array_or_string")
        if self.peek() not in (",",closing):raise Refusal("unproved_spread_operand_boundary")
        self.spread_witness+=1
        self.tags.add("pinned-bounded-array-string-spread")

    def args(self,depth):
        if depth>28:raise Refusal("expression_depth")
        self.need("(")
        for i in range(32):
            if self.take(")"):return
            if self.rest():self.read_spread_value(depth,")")
            else:self.expr(depth+1)
            if self.take(")"):return
            self.need(",")
        raise Refusal("argument_limit")

    def ordinary_array(self,depth):
        self.need("[")
        for _ in range(64):
            if self.take("]"):return self.postfix("aggregate",depth)
            if self.take(","):continue
            if self.rest():self.read_spread_value(depth,"]")
            else:self.expr(depth+1)
            if self.take("]"):return self.postfix("aggregate",depth)
            self.need(",")
        raise Refusal("array_literal_limit")

    def method_binding(self,depth):
        if len(self.scopes)!=1 or self.inductor is not None:raise Refusal("method_scope")
        self.i+=1
        place=self.i
        local=self.declare_name()
        self.need("=");self.need("{")
        key=self.name()
        if key in base.PROTECTED or key.startswith("$"):raise Refusal("method_identifier")
        self.inline_count+=1
        if self.inline_count>16:raise Refusal("closure_count")
        scope=f"@closure:{self.inline_count}"
        self.scopes.append(scope);self.locals.append(set())
        self.ordinary_scopes.add(scope)
        self.parameters();self.body(depth+1)
        self.locals.pop();self.scopes.pop()
        self.take(",");self.need("}");self.semicolon()
        # The sole local ordinary object remains a stable receiver/identity.
        # Don't admit other aliases or any reads/writes except direct
        # calls with this exact local identifier and this exact slot.
        for i,(_,v,_) in enumerate(self.ts):
            if v!=local or i==place:continue
            if i+3>=len(self.ts) or [x[1] for x in self.ts[i+1:i+4]]!=[".",key,"("]:
                raise Refusal("unproved_mutable_or_aliased_method_binding")
        self.methods[local,key]=scope
        self.method_witness+=1
        self.tags.add("pinned-ordinary-concise-method")

    def statement(self,top,depth):
        if (self.peek() in {"let","const","var"} and self.peek(2)=="=" and
            self.peek(3)=="{" and IDENT.fullmatch(self.peek(4)) and self.peek(5)=="("):
            if not top:raise Refusal("nonlocal_method_record")
            return self.method_binding(depth)
        if tuple(self.peek(i) for i in range(3))==("assert",".","throws") and top and not self.throws_shape:
            self.i+=3;self.need("(")
            if self.name() not in {"TypeError","ReferenceError"}:raise Refusal("formal_exception_class")
            self.need(",")
            fn=self.take("function")
            self.need("(");self.need(")")
            if not fn:self.need("=>")
            self.need("{")
            self.locals.append(set())
            before=self.pattern_sites+self.formal_witness+self.spread_witness
            self.throws_shape=True
            self.statement(False,depth+1)
            self.throws_shape=False
            if self.pattern_sites+self.formal_witness+self.spread_witness<=before:
                raise Refusal("formal_thunk_unproved")
            self.locals.pop()
            self.need("}");self.need(")")
            self.asserts+=1;self.dynamic_checks+=1;self.semicolon();return
        return super().statement(top,depth)

    def atom(self,depth,allow_missing=False):
        target=self.methods.get((self.peek(),self.peek(2)))
        if target is not None and self.peek(1)=="." and self.peek(3)=="(" and self.bound(self.peek()):
            if self.inductor is not None or len(self.scopes)!=1:raise Refusal("method_call_graph_scope")
            self.i+=3
            self.edges[self.scopes[-1]][target]+=1
            self.args(depth+1)
            return self.postfix("primitive",depth)
        if self.peek()=="[":
            return self.ordinary_array(depth)
        return super().atom(depth,allow_missing)

    def program(self):
        count,tags=it.IterableIterations.program(self)
        if not (self.formal_witness or self.spread_witness or self.method_witness):
            raise Refusal("no_formal_method_or_spread_witness")
        return count,tags

class WiderFormal(Formal):
    def atom(self,depth,allow_missing=False):
        if self.peek()=="this" and self.scopes[-1] in getattr(self,"ordinary_method_scopes",set()) and self.peek(1)==".":
            self.i+=2
            self.key(False)
            if self.peek()=="(":raise Refusal("dynamic_method_this_call")
            return self.postfix("property",depth)
        target=self.methods.get((self.peek(),self.peek(2)))
        if target is not None and self.peek(1)=="." and self.bound(self.peek()):
            if self.peek(3)=="." and self.peek(4) in {"name","length"}:
                self.i+=5
                self.tags.add("pinned-concise-method-metadata")
                return self.postfix("primitive",depth)
            if allow_missing and self.peek(3)!="(":
                self.i+=3
                return "function"
        return super().atom(depth,allow_missing)

    def statement(self,top,depth):
        if (self.peek() in {"let","const","var"} and self.peek(2)=="=" and self.peek(3)=="{" and
            self.detect_methods_in_record()):
            if not top:raise Refusal("nonlocal_method_record")
            return self.method_binding(depth)
        if self.peek()=="throw" and self.peek(1)=="new" and self.peek(2)=="Test262Error" and len(self.scopes)>1:
            self.i+=3;self.need("(")
            if not self.take(")"):self.expr(depth+1);self.need(")")
            self.semicolon();return
        if tuple(self.peek(i) for i in range(3))==("assert",".","throws") and top and not self.throws_shape:
            self.i+=3;self.need("(")
            if self.name() not in {"TypeError","ReferenceError","Test262Error"}:raise Refusal("formal_exception_class")
            self.need(",");fn=self.take("function")
            self.need("(");self.need(")")
            if not fn:self.need("=>")
            self.need("{")
            self.locals.append(set())
            before=self.pattern_sites+self.formal_witness+self.spread_witness
            calls=sum(self.edges[self.scopes[-1]].values())
            self.throws_shape=True
            self.statement(False,depth+1)
            self.throws_shape=False
            if self.pattern_sites+self.formal_witness+self.spread_witness<=before and sum(self.edges[self.scopes[-1]].values())-calls!=1:
                raise Refusal("formal_thunk_unproved")
            self.locals.pop()
            self.need("}")
            if self.take(","):self.expr(depth+1)
            self.need(")")
            self.asserts+=1;self.dynamic_checks+=1;self.semicolon();return
        return super().statement(top,depth)

    def detect_methods_in_record(self):
        depth=0
        for i,(_,t,_) in enumerate(self.ts[self.i+3:],self.i+3):
            if t in ("{","[","("):
                if t=="(" and depth==1 and i>1 and IDENT.fullmatch(self.ts[i-1][1]) and self.ts[i-2][1] in ("{",","):
                    return True
                depth+=1
            if t in ("}","]",")"):
                depth-=1
                if not depth:return False
        return False

    def method_binding(self,depth):
        if len(self.scopes)!=1 or self.inductor is not None:raise Refusal("method_scope")
        self.i+=1
        place=self.i
        local=self.declare_name()
        self.need("=");self.need("{")
        methods={}
        fields=set()
        if not hasattr(self,"ordinary_method_scopes"):self.ordinary_method_scopes=set()
        while not self.take("}"):
            key=self.name()
            if key in fields or key in base.PROTECTED or key.startswith("$"):raise Refusal("method_identifier")
            fields.add(key)
            if len(fields)>16:raise Refusal("method_record_size")
            if self.take(":"):
                self.expr(depth+1)
            else:
                self.inline_count+=1
                if self.inline_count>16:raise Refusal("closure_count")
                scope=f"@closure:{self.inline_count}"
                self.scopes.append(scope);self.locals.append(set())
                self.ordinary_scopes.add(scope);self.ordinary_method_scopes.add(scope)
                self.parameters();self.body(depth+1)
                self.locals.pop();self.scopes.pop()
                methods[key]=scope
            if self.take("}"):break
            self.need(",")
        self.semicolon()
        if not methods:raise Refusal("no_closed_method")
        for i,(_,v,_) in enumerate(self.ts):
            if v!=local or i==place:continue
            tail=[x[1] for x in self.ts[i+1:i+6]]
            if len(tail)<3 or tail[0]!="." or tail[1] not in methods:
                raise Refusal("unproved_mutable_or_aliased_method_binding")
            if tail[2]=="(":continue
            if len(tail)>=4 and tail[2]=="." and tail[3] in ("name","length"):
                if len(tail)<5 or tail[4] not in base.ASSIGN|{"++","--","("}:continue
            if i and self.ts[i-1][1]=="typeof":continue
            raise Refusal("unsafe_method_slot_use")
        self.methods.update({(local,k):v for k,v in methods.items()})
        self.method_witness+=len(methods)
        self.tags.add("pinned-ordinary-concise-method")


def classify(raw,wide=False):
    if len(raw)>8150:raise Refusal("source_limit")
    try:
        src=raw.decode()
        m=base.META.search(src)
        if m is None:raise Refusal("metadata_missing")
        info=yaml.safe_load(m[1])
    except (yaml.YAMLError,UnicodeError):raise Refusal("metadata_invalid")
    if not isinstance(info,dict) or info.get("negative"):raise Refusal("positive_classic_only")
    marks=set(info.get("features") or ())
    if not marks&FEATURES and not LEXICAL_WITNESS.search(raw[m.end():]):raise Refusal("not_formal_spread_candidate")
    flags=info.get("flags") or []
    if not isinstance(flags,list) or len(set(flags))!=len(flags):raise Refusal("metadata_invalid")
    flags=[x for x in flags if x!="generated"]
    if flags not in ([],["noStrict"],["onlyStrict"]):raise Refusal("special_execution_mode")
    includes=info.get("includes") or []
    if includes not in ([],["compareArray.js"]):raise Refusal("external_fixture_helpers")
    if "__zig_test262_phase_start_v16" in src:raise Refusal("phase_marker_outside_harness")
    n,tags=(WiderFormal if wide else Formal)(src,includes).program()
    modes=["strict"] if flags==["onlyStrict"] else (["non_strict"] if flags==["noStrict"] else ["non_strict","strict"])
    return src,n,modes,tags


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("repo","output","prior-ids","chromium","harness","sealed-inventory"):
        p.add_argument("--"+k,type=Path,required=k in ("repo","output"))
    p.add_argument("--inventory-only",action="store_true")
    p.add_argument("--whole-language",action="store_true")
    p.add_argument("--wide-formals",action="store_true")
    a=p.parse_args()
    universe=base.inventory(a.repo)
    if len(universe)!=54126:raise ValueError("wrong fixed inventory")
    scope=("test/language/","test/built-ins/")
    chosen=[(p,blob) for p,blob in universe if p.startswith(scope) and "_FIXTURE" not in p.rsplit("/",1)[1]]
    count=len(chosen)
    frozen=json.loads(a.sealed_inventory.read_bytes()) if a.sealed_inventory else None
    if frozen:
        if frozen["pin"]!=base.PIN or frozen["attempted_modes"]!=0 or count!=frozen["candidate_paths"] or bool(frozen.get("whole_language"))!=a.whole_language or bool(frozen.get("wide_formals"))!=a.wide_formals:
            raise ValueError("wrong sealed destructuring roster")
        known=frozen["admitted_details"]
        chosen=[(p,blob) for p,blob in chosen if p in known]
        if len(chosen)!=len(known) or any(blob!=known[p]["blob"] for p,blob in chosen):raise ValueError("changed pinned roster")
    refusal=Counter(frozen["refused"] if frozen else {})
    details,rows={},[]
    for p,blob,raw in base.all_blobs(a.repo,chosen):
        if raw is None:raise ValueError("missing pinned source")
        try:src,n,modes,tags=classify(raw,a.wide_formals)
        except Refusal as e:refusal[str(e)]+=1;continue
        details[p]=dict(blob=blob,sha256=it.digest(raw),modes=modes,tags=tags)
        rows.extend(dict(path=p,id=f"{p}#{mode}",mode=mode,source=src,syntactic_assertions=n) for mode in modes)
    if frozen and details!=known:raise ValueError("changed destructuring sealed admission")
    report=dict(pin=base.PIN,standalone=53832,support=294,tracked=54126,candidate_paths=count,whole_language=a.whole_language,wide_formals=a.wide_formals,
                admitted=len(details),admitted_details=details,enrolled_modes=len(rows),attempted_modes=0,refused=dict(refusal))
    print(json.dumps({k:report[k] for k in ("candidate_paths","admitted","enrolled_modes","refused")}),flush=True)
    if not a.inventory_only:
        if not a.chromium or not a.harness or not a.prior_ids:p.error("both engines and prior proof required")
        chrome,version,sha=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
        if sha!=it.CHROME_SHA:raise ValueError("wrong pinned Chromium")
        harness=a.harness.resolve()
        base.verify_harness(str(harness))
        actual=list(it.run(chrome,harness,rows,cmp.exact_helpers(a.repo)))
        paths=defaultdict(list)
        for x in actual:paths[x["path"]].append(x)
        good={k for k,rs in paths.items() if len(rs)==len(details[k]["modes"]) and all(r["zig"]==r["chromium"]=="match" for r in rs)}
        prior=set(json.loads(a.prior_ids.read_bytes()))
        if len(prior)!=4607:raise ValueError("wrong checkpoint count")
        report.update(attempted_modes=len(actual),browser=dict(version=version,sha256=sha),native_sha256=it.digest(harness.read_bytes()),
                      verified_all_required_modes=len(good),verified_ids=sorted(good),new_ids=sorted(good-prior),
                      unique_new_verified=len(good-prior),counts=base.summary(actual),results=actual)
        print(json.dumps({k:report[k] for k in ("counts","verified_all_required_modes","unique_new_verified")}),flush=True)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")


if __name__=="__main__":main()
