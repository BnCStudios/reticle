"""Exact Test262 ordinary classes with bounded calls and no arbitrary effects."""
import argparse
from collections import Counter,defaultdict
import importlib.util
import json
from pathlib import Path
import re
import hashlib
import subprocess
import yaml
HERE=Path(__file__).resolve().parent
s=importlib.util.spec_from_file_location("sealed_formal_substrate",HERE/"iterations-formals.py")
formal=importlib.util.module_from_spec(s);s.loader.exec_module(formal)
base=formal.base
it=formal.it
dstr=formal.dstr
Refusal=base.Refusal
IDENT=formal.IDENT
PROPERTY_HELPER_SHA="e2c648048dd2e51b393f1a65391d7348e148ac3646b38f34ae169790f513692e"
CLASS_API={"getPrototypeOf","getOwnPropertyDescriptor","getOwnPropertyNames","hasOwn","keys","isExtensible"}
SCOPES=("test/language/statements/class/","test/language/expressions/class/","test/language/expressions/instanceof/",
        "test/language/expressions/new/","test/language/expressions/super/")


class Classes(formal.WiderFormal):
    def __init__(self,src,includes,heritage=False,nested=False,static_methods=False):
        super().__init__(src,includes)
        self.classes={}
        self.instances={}
        self.instance_methods={}
        self.method_aliases={}
        self.class_serial=0
        self.class_owners={}
        self.heritage=heritage
        self.nested=nested
        self.static_methods=static_methods
        self.class_sites=0
        self.ordinary_method_scopes=set()
        self.last_class=None
        self.helper_calls=0

    def stable_local(self,name,position):
        # A class object/instance/method tracked as a call target cannot have a
        # different initialized binding in another lexical scope or be rebound.
        for i,(_,v,_) in enumerate(self.ts):
            if v!=name or i==position:continue
            left=self.ts[i-1][1] if i else ""
            right=self.ts[i+1][1] if i+1<len(self.ts) else ""
            if left=="." or right==":":continue
            after_group=self.ts[i+2][1] if right==")" and i+2<len(self.ts) else ""
            if (right in base.ASSIGN|{"++","--"} or after_group in base.ASSIGN or
                left in {"var","let","const","function","class","++","--","catch"}):
                raise Refusal("unproved_stable_class_binding")
            # A spuriously matching parameter shadows the class identity.
            if right in (",",")"):
                j=i-1
                while j>=0 and self.ts[j][1] not in ("(",";","{","}"):j-=1
                if j>=1 and (self.ts[j-1][1]=="function" or j>=2 and self.ts[j-2][1]=="function"):
                    raise Refusal("unproved_parameter_shadow_of_class_binding")

    def resolved_method(self,c,key,static=False):
        while c is not None:
            entry=self.classes[c]
            bucket=entry["statics"] if static else entry["methods"]
            if key in bucket:return bucket[key]
            c=entry["base"]
        return None

    def constructor_scope(self,c):
        while c is not None:
            entry=self.classes[c]
            if "constructor" in entry["methods"]:return entry["methods"]["constructor"]
            c=entry["base"]
        return None

    def declare_class(self,local=None,declare=False):
        self.need("class")
        if len(self.scopes)!=1 or self.inductor is not None:
            raise Refusal("nonlocal_class_declaration")
        private=None
        if self.peek()!="extends" and self.peek()!="{":
            if declare:
                at=self.i
                private=self.declare_name()
                self.stable_local(private,at)
                local=private
            else:
                private=self.name()
                if private in base.PROTECTED:raise Refusal("protected_class_private_name")
        elif declare:raise Refusal("class_declaration_needs_name")
        self.class_serial+=1
        name=local or f"@class:{self.class_serial}"
        if name in self.classes:raise Refusal("ambiguous_class_binding")
        inherited=None
        if self.take("extends"):
            if not self.heritage:raise Refusal("class_heritage_unavailable_in_profile")
            if self.nested and self.peek()=="class":
                self.declare_class()
                inherited=self.last_class
            elif self.nested and self.peek()=="(" and self.peek(1)=="class":
                self.need("(");self.declare_class();self.need(")")
                inherited=self.last_class
            else:
                inherited=self.name()
                if inherited not in self.classes or not self.bound(inherited):raise Refusal("class_heritage_not_closed")
        self.need("{")
        methods={}
        statics={}
        while not self.take("}"):
            if self.take(";"):continue
            is_static=self.static_methods and self.peek()=="static" and self.peek(1)!="("
            if is_static:self.i+=1
            key=self.name()
            bucket=statics if is_static else methods
            if not IDENT.fullmatch(key) or (key in base.PROTECTED and key!="constructor") or key in bucket:
                raise Refusal("unproved_ordinary_class_member")
            self.inline_count+=1
            if self.inline_count>20 or len(methods)+len(statics)>12:raise Refusal("class_member_capacity")
            method=f"@closure:{self.inline_count}"
            bucket[key]=method
            if is_static:self.tags.add("ordinary-native-class-static-member")
            self.scopes.append(method);self.locals.append(set())
            self.class_owners[method]=name
            self.ordinary_scopes.add(method);self.ordinary_method_scopes.add(method)
            if private:self.locals[-1].add(private)
            self.parameters();self.body(1)
            self.locals.pop();self.scopes.pop()
        self.classes[name]=dict(methods=methods,statics=statics,base=inherited,private=private)
        self.class_sites+=1
        self.tags.add("ordinary-native-class-declaration" if declare else "ordinary-native-class-expression")
        if inherited:self.tags.add("ordinary-native-class-heritage")
        self.last_class=name
        return "class-reference"

    def props(self,c,depth,kind):
        if self.take("."):
            key=self.name()
            if kind=="class":
                if key in {"name","length"}:return self.postfix("primitive",depth)
                if key=="prototype":return self.props(c,depth,"prototype")
                if not self.static_methods or self.resolved_method(c,key,True) is None:
                    raise Refusal("unknown_class_object_property")
            if key=="constructor" and kind!="class":
                if self.peek()=="(":raise Refusal("unproved_borrowed_class_constructor")
                return self.props(c,depth,"class")
            method=self.resolved_method(c,key,kind=="class")
            if method is not None:
                if self.take("."):
                    prop=self.name()
                    if prop=="call" and self.peek()=="(":
                        if self.inductor is not None or self.scopes[-1] in self.class_owners:
                            raise Refusal("unproved_method_call_context")
                        self.edges[self.scopes[-1]][method]+=1
                        self.args(depth+1)
                        self.tags.add("ordinary-native-extracted-class-method-call")
                        return self.postfix("primitive",depth)
                    if prop not in {"name","length"}:raise Refusal("method_metadata_only")
                    return self.postfix("primitive",depth)
                if self.peek()=="(":
                    if self.inductor is not None or self.scopes[-1] in self.class_owners:
                        raise Refusal("unproved_method_call_context")
                    self.edges[self.scopes[-1]][method]+=1
                    self.args(depth+1)
                    self.tags.add("ordinary-native-class-static-call" if kind=="class" else "ordinary-native-class-method-call")
                    return self.postfix("primitive",depth)
                if self.nested:
                    self.last_callable=method
                    return "callable-value"
                return "function"
            if self.peek()=="(":raise Refusal("unproved_class_property_call")
            if key in base.PROTECTED:raise Refusal("unproved_class_field")
            return self.postfix("property",depth)
        return ("class-reference" if kind=="class" else "class-prototype" if kind=="prototype" else "class-instance")

    def atom(self,depth,allow_missing=False):
        if depth>28:raise Refusal("expression_depth")
        lead=self.peek()
        if lead=="verifyProperty" and "propertyHelper.js" in self.includes:
            self.i+=1
            self.need("(")
            self.expr(depth+1)
            self.need(",")
            if self.peek().strip(chr(34)+chr(39)) in {"name","length","prototype","constructor"} and self.ts[self.i][0]=="string":
                self.i+=1
            else:self.key(True)
            self.need(",")
            keys=set()
            if self.take("undefined"):
                n=2
            else:
                self.need("{")
                while not self.take("}"):
                    if not self.peek():raise Refusal("incomplete_class_descriptor")
                    key=self.key(self.ts[self.i][0]!="name")
                    if key not in {"value","writable","enumerable","configurable"} or key in keys:
                        raise Refusal("unsupported_class_descriptor_check")
                    keys.add(key)
                    self.need(":");self.expr(depth+1)
                    if self.take("}"):break
                    self.need(",")
                n=4+len(keys)
            if self.take(","):
                self.need("{");self.need("restore");self.need(":")
                if not (self.take("true") or self.take("false")):raise Refusal("class_descriptor_restore_literal")
                self.need("}")
            self.need(")")
            self.asserts+=n;self.dynamic_checks+=n;self.helper_calls+=1
            self.tags.add("ordinary-native-class-pinned-descriptor-check")
            return self.postfix("primitive",depth)
        if lead=="class":
            self.cost[self.scopes[-1]]+=1
            self.declare_class()
            return self.props(self.last_class,depth,"class")
        if lead=="new" and (self.peek(1) in self.classes and self.bound(self.peek(1)) or
            self.nested and (self.peek(1)=="class" or self.peek(1)=="(" and self.peek(2)=="class")):
            if self.inductor is not None or self.scopes[-1] in self.class_owners:
                raise Refusal("unproved_nested_or_iterated_constructor")
            self.cost[self.scopes[-1]]+=1
            self.i+=1
            if self.peek() in ("(","class"):
                paren=self.take("(")
                self.declare_class()
                if paren:self.need(")")
                c=self.last_class
            else:c=self.name()
            owner=self.constructor_scope(c)
            if owner is not None:self.edges[self.scopes[-1]][owner]+=1
            if self.peek()=="(":self.args(depth+1)
            self.tags.add("ordinary-native-class-construction")
            self.last_class=c
            return self.props(c,depth,"instance")
        if lead in self.classes and self.bound(lead):
            self.i+=1
            if self.peek()=="(":
                if not self.throws_shape:raise Refusal("class_direct_call_outside_typeerror_probe")
                self.args(depth+1)
                return "primitive"
            return self.props(lead,depth,"class")
        if lead in self.instances and self.bound(lead):
            self.i+=1
            if self.peek()=="(":raise Refusal("instance_not_a_closed_callable")
            return self.props(self.instances[lead],depth,"instance")
        if self.nested and [self.peek(i) for i in range(4)]==["Reflect",".","construct","("]:
            if len(self.scopes)!=1 or self.inductor is not None or self.bound("Reflect"):
                raise Refusal("unproved_reflect_constructor_context")
            self.i+=4
            c=self.name()
            if c not in self.classes or not self.bound(c):raise Refusal("reflect_constructor_outside_class_scope")
            self.need(",")
            r=self.peek()
            if r=="[":self.atom(depth+1)
            elif self.peek(1) in (",",")") and self.proven_local(r,False):self.i+=1
            else:raise Refusal("reflect_argument_array_not_closed")
            derived=c
            if self.take(","):
                derived=self.name()
                if derived not in self.classes or not self.bound(derived):raise Refusal("reflect_newtarget_outside_class_scope")
            self.need(")")
            target=self.constructor_scope(c)
            if target:self.edges[self.scopes[-1]][target]+=1
            self.last_class=derived
            self.tags.add("ordinary-native-class-reflect-construction")
            return self.props(derived,depth,"instance")
        if lead=="Object" and self.peek(1)=="." and self.peek(2) in CLASS_API:
            self.i+=3;self.args(depth+1)
            return self.postfix("primitive",depth)
        return super().atom(depth,allow_missing)

    def expr(self,depth=0,allow_missing=False):
        if depth>28:raise Refusal("expression_depth")
        if (self.peek()=="this" and self.scopes[-1] in self.ordinary_method_scopes and
            self.peek(1)=="." and self.peek(3) in base.ASSIGN|{"++","--"}):
            self.i+=2
            self.key(False)
            update=self.peek()
            self.i+=1
            if update in base.ASSIGN:self.expr(depth+1)
            self.tags.add("ordinary-native-class-this-field-write")
            return "primitive"
        value=super().expr(depth,allow_missing)
        if self.take("instanceof"):
            target=self.name()
            if target not in {"Object","Function"} and (target not in self.classes or not self.bound(target)):
                raise Refusal("unproved_class_instanceof_target")
            self.tags.add("ordinary-native-class-instanceof")
            while self.peek() in base.BINARY:
                self.i+=1;self.atom(depth+1)
            return "primitive"
        return value

    def statement(self,top,depth):
        if self.peek()=="class":
            self.declare_class(declare=True)
            return
        if self.peek() in ("let","var","const") and self.peek(2)=="=" and (
            self.peek(3)=="class" or self.peek(3)=="new" and (self.peek(4) in self.classes or self.nested and self.peek(4) in ("class","("))
            or self.nested and [self.peek(i) for i in (3,4,5)]==["Reflect",".","construct"]
        ):
            if not top or len(self.scopes)!=1:raise Refusal("nonlocal_typed_class_binding")
            self.i+=1
            at=self.i
            local=self.declare_name()
            self.stable_local(local,at)
            self.need("=")
            if self.peek()=="class":
                self.declare_class(local)
            else:
                got=self.atom(depth+1)
                if got!="class-instance" or self.last_class is None:raise Refusal("unproved_new_class_binding")
                self.instances[local]=self.last_class
            self.semicolon()
            return
        # Exact std constructor callability check: a bare closed class value
        # is passed to the real assertion harness, never emulated by Python.
        if [self.peek(i) for i in range(6)]==["assert",".","throws","(","TypeError",","] and self.peek(6) in self.classes and self.peek(7)==")":
            self.i+=8;self.asserts+=1;self.dynamic_checks+=1
            self.semicolon();return
        return super().statement(top,depth)

    def program(self):
        count,tags=it.IterableIterations.program(self)
        if not self.class_sites:raise Refusal("no_closed_class_definition")
        return count,tags


def classify(raw,heritage,property_helpers,nested=False,static_methods=False):
    if len(raw)>8150:raise Refusal("source_limit")
    try:
        src=raw.decode()
        m=base.META.search(src)
        if m is None:raise Refusal("metadata_missing")
        info=yaml.safe_load(m[1])
    except (yaml.YAMLError,UnicodeError):raise Refusal("metadata_invalid")
    if not isinstance(info,dict) or info.get("negative"):raise Refusal("positive_classic_only")
    if "class" not in src[m.end():]:raise Refusal("no_class_candidate")
    flags=info.get("flags") or []
    if not isinstance(flags,list) or len(set(flags))!=len(flags):raise Refusal("metadata_invalid")
    flags=[x for x in flags if x!="generated"]
    if flags not in ([],["noStrict"],["onlyStrict"]):raise Refusal("special_execution_mode")
    includes=info.get("includes") or []
    if includes not in ([],["compareArray.js"]) and (not property_helpers or includes!=["propertyHelper.js"]):raise Refusal("external_fixture_helpers")
    if "__zig_test262_phase_start_v16" in src:raise Refusal("phase_marker_outside_harness")
    n,tags=Classes(src,includes,heritage,nested,static_methods).program()
    modes=["strict"] if flags==["onlyStrict"] else (["non_strict"] if flags==["noStrict"] else ["non_strict","strict"])
    return src,n,modes,tags,includes


def run_classes(chrome,harness,rows,repo):
    helper=dstr.cmp.exact_helpers(repo)
    raw=subprocess.check_output(["git","-C",str(repo),"show",base.PIN+":harness/propertyHelper.js"])
    if hashlib.sha256(raw).hexdigest()!=PROPERTY_HELPER_SHA:
        raise ValueError("wrong exact propertyHelper script")
    helper.append(raw.decode())
    ordinary=[r for r in rows if "propertyHelper.js" not in r["includes"]]
    properties=[r for r in rows if "propertyHelper.js" in r["includes"]]
    yield from it.run(chrome,harness,ordinary,helper)
    scope,original=dstr.cmp.install_bridge(helper)
    try:
        for i in range(0,len(properties),80):
            current=properties[i:i+80]
            for r,ref in zip(current,base.run_browser(chrome,current),strict=True):
                expected={"assertions":ref["assertions"] if ref["entered"] and ref["error"] is None and not ref["assertion_failed"] and ref["assertions"]>0 else -1}
                text=('"use strict";\n' if r["mode"]=="strict" else "")+r["source"]
                proc=subprocess.run([str(harness),"--phase-json","--property-helper"],input=text.encode(),
                       capture_output=True,timeout=2,env={"LANG":"C","LC_ALL":"C"})
                try:
                    if proc.returncode or proc.stderr or len(proc.stdout)>512:raise ValueError("bad diagnostic")
                    native=json.loads(proc.stdout)
                    if set(native)!={"assertions","phase","assertion_failed","error_name"}:
                        raise ValueError("invalid native diagnostic")
                    zig=base.status(native,expected,True)
                except (RuntimeError,ValueError,subprocess.SubprocessError):
                    native=None
                    zig="error"
                yield dict({k:v for k,v in r.items() if k!="source"},expectation=expected,zig=zig,
                           chromium=base.status(ref,expected,False),zig_observed=native,chromium_observed=ref)
    finally:scope["JAVASCRIPT"]=original

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("repo","output","prior-ids","chromium","harness","sealed-inventory"):
        p.add_argument("--"+k,type=Path,required=k in ("repo","output"))
    p.add_argument("--inventory-only",action="store_true")
    p.add_argument("--whole-language",action="store_true")
    p.add_argument("--heritage",action="store_true")
    p.add_argument("--property-helpers",action="store_true")
    p.add_argument("--nested-classes",action="store_true")
    p.add_argument("--static-methods",action="store_true")
    a=p.parse_args()
    universe=base.inventory(a.repo)
    if len(universe)!=54126:raise ValueError("wrong fixed inventory")
    scope=("test/language/","test/built-ins/") if a.whole_language else SCOPES
    chosen=[(p,blob) for p,blob in universe if p.startswith(scope) and "_FIXTURE" not in p.rsplit("/",1)[1]]
    count=len(chosen)
    frozen=json.loads(a.sealed_inventory.read_bytes()) if a.sealed_inventory else None
    if frozen:
        if frozen["pin"]!=base.PIN or frozen["attempted_modes"]!=0 or count!=frozen["candidate_paths"] or bool(frozen.get("whole_language"))!=a.whole_language or bool(frozen.get("heritage"))!=a.heritage or bool(frozen.get("property_helpers"))!=a.property_helpers or bool(frozen.get("nested_classes"))!=a.nested_classes or bool(frozen.get("static_methods"))!=a.static_methods:
            raise ValueError("wrong sealed destructuring roster")
        known=frozen["admitted_details"]
        chosen=[(p,blob) for p,blob in chosen if p in known]
        if len(chosen)!=len(known) or any(blob!=known[p]["blob"] for p,blob in chosen):raise ValueError("changed pinned roster")
    refusal=Counter(frozen["refused"] if frozen else {})
    details,rows={},[]
    for p,blob,raw in base.all_blobs(a.repo,chosen):
        if raw is None:raise ValueError("missing pinned source")
        try:src,n,modes,tags,includes=classify(raw,a.heritage,a.property_helpers,a.nested_classes,a.static_methods)
        except Refusal as e:refusal[str(e)]+=1;continue
        details[p]=dict(blob=blob,sha256=it.digest(raw),modes=modes,tags=tags,includes=includes)
        rows.extend(dict(path=p,id=f"{p}#{mode}",mode=mode,source=src,syntactic_assertions=n,includes=includes) for mode in modes)
    if frozen and details!=known:raise ValueError("changed destructuring sealed admission")
    report=dict(pin=base.PIN,standalone=53832,support=294,tracked=54126,candidate_paths=count,whole_language=a.whole_language,heritage=a.heritage,property_helpers=a.property_helpers,nested_classes=a.nested_classes,static_methods=a.static_methods,
                admitted=len(details),admitted_details=details,enrolled_modes=len(rows),attempted_modes=0,refused=dict(refusal))
    print(json.dumps({k:report[k] for k in ("candidate_paths","admitted","enrolled_modes","refused")}),flush=True)
    if not a.inventory_only:
        if not a.chromium or not a.harness or not a.prior_ids:p.error("both engines and prior proof required")
        chrome,version,sha=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
        if sha!=it.CHROME_SHA:raise ValueError("wrong pinned Chromium")
        harness=a.harness.resolve()
        base.verify_harness(str(harness))
        actual=list(run_classes(chrome,harness,rows,a.repo))
        paths=defaultdict(list)
        for x in actual:paths[x["path"]].append(x)
        good={k for k,rs in paths.items() if len(rs)==len(details[k]["modes"]) and all(r["zig"]==r["chromium"]=="match" for r in rs)}
        prior=set(json.loads(a.prior_ids.read_bytes()))
        if len(prior)!=4829:raise ValueError("wrong checkpoint count")
        report.update(attempted_modes=len(actual),browser=dict(version=version,sha256=sha),native_sha256=it.digest(harness.read_bytes()),
                      verified_all_required_modes=len(good),verified_ids=sorted(good),new_ids=sorted(good-prior),
                      unique_new_verified=len(good-prior),counts=base.summary(actual),results=actual)
        print(json.dumps({k:report[k] for k in ("counts","verified_all_required_modes","unique_new_verified")}),flush=True)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")


if __name__=="__main__":main()
