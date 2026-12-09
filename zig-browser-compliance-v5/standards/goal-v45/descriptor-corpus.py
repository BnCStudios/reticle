"""Exact pinned Test262 own-data descriptors and ordinary integrity/keys."""
import argparse
from collections import Counter, defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import yaml
HERE=Path(__file__).resolve().parent

def dependency(name,path):
    s=importlib.util.spec_from_file_location(name,path)
    m=importlib.util.module_from_spec(s);s.loader.exec_module(m)
    return m

boxed=dependency("descriptor_boxed_grammar",HERE.parent/"goal-v44/legacy-boxed.py")
array_compare=dependency("descriptor_pinned_helpers",HERE.parent/"goal-v44/array-compare-v44.py")
base=boxed.base
Refusal=base.Refusal
METHODS={"defineProperty","defineProperties","getOwnPropertyDescriptor","getOwnPropertyNames","keys","hasOwn",
         "preventExtensions","isExtensible","freeze","isFrozen","seal","isSealed"}
OWN_METHODS={"hasOwnProperty","propertyIsEnumerable"}
PROPERTY_HELPER="e2c648048dd2e51b393f1a65391d7348e148ac3646b38f34ae169790f513692e"
ALLOWED_INCLUDE={"propertyHelper.js","compareArray.js"}
WITNESS=re.compile(rb"\b(?:verifyProperty|Object\s*\.\s*(?:"+"|".join(sorted(METHODS)).encode()+rb")|(?:hasOwnProperty|propertyIsEnumerable)\s*\()")
LEGACY_HELPERS={"verifyEqualTo","verifyWritable","verifyNotWritable","verifyEnumerable","verifyNotEnumerable","verifyConfigurable","verifyNotConfigurable"}
PROTECTED_NAMES={"verifyProperty","compareArray"}|LEGACY_HELPERS
LEGACY_WITNESS=re.compile(rb"\b(?:"+"|".join(sorted(LEGACY_HELPERS)).encode()+rb")\s*\(")

class Descriptor(boxed.IntrinsicBoxed):
    methods=METHODS
    own_methods=OWN_METHODS
    def __init__(self,src,includes):
        super().__init__(src,None,True)
        self.descriptor_uses=0
        self.includes=includes
        self.observable=0
        if self.functions & PROTECTED_NAMES:raise Refusal("descriptor_helper_shadowed")

    def declare_name(self,*,parameter=False):
        if self.peek() in PROTECTED_NAMES:raise Refusal("descriptor_helper_shadowed")
        return super().declare_name(parameter=parameter)

    def verify_literal(self,allowed,depth):
        self.need("{")
        seen=set()
        while not self.take("}"):
            if not self.peek():raise Refusal("incomplete_verifyProperty_shape")
            k=self.key(self.ts[self.i][0]!="name")
            if k not in allowed or k in seen:raise Refusal("unsupported_verifyProperty_shape")
            seen.add(k)
            self.need(":")
            if allowed=={"restore"}:
                if not (self.take("true") or self.take("false")):raise Refusal("verifyProperty_restore_literal")
            else:self.expr(depth+1)
            if self.take("}"):break
            self.need(",")
        return seen

    def atom(self,depth,allow_missing=False):
        if depth>28:raise Refusal("expression_depth")
        head=self.peek()
        if head=="Object" and self.peek(1)=="." and self.peek(2) in self.methods:
            self.cost[self.scopes[-1]]+=1
            name=self.peek(2)
            self.i+=3
            self.args(depth+1)
            self.descriptor_uses+=1
            self.tags.add("descriptor-"+name)
            return self.postfix("primitive",depth)
        if head=="verifyProperty" and "propertyHelper.js" in self.includes:
            self.cost[self.scopes[-1]]+=1
            self.i+=1
            self.need("(");self.expr(depth+1);self.need(",");self.key(True);self.need(",")
            if self.take("undefined"):n=2
            else:n=4+len(self.verify_literal({"value","writable","enumerable","configurable"},depth))
            if self.take(","):self.verify_literal({"restore"},depth)
            self.need(")")
            self.asserts+=n*self.assertion_multiplier
            self.observable+=1;self.descriptor_uses+=1
            self.tags.add("pinned-verifyProperty-data")
            return self.postfix("primitive",depth)
        if head=="compareArray" and "compareArray.js" in self.includes:
            self.cost[self.scopes[-1]]+=1
            self.i+=1
            self.args(depth+1)
            return self.postfix("primitive",depth)
        if self.take("delete"):
            self.cost[self.scopes[-1]]+=1
            parens=self.take("(")
            name=self.name()
            if not self.bound(name) or self.postfix("reference",depth)!="property":
                raise Refusal("unproved_descriptor_delete_target")
            if parens:self.need(")")
            return "primitive"
        return super().atom(depth,allow_missing)

    def postfix(self,value,depth):
        if self.peek()=="." and self.peek(1) in self.own_methods and self.peek(2)=="(":
            method=self.peek(1)
            self.i+=2
            self.args(depth+1)
            self.descriptor_uses+=1
            self.tags.add("descriptor-"+method)
            return "primitive"
        return super().postfix(value,depth)

    def statement(self,top,depth):
        if self.peek()=="assert":
            if depth>24:raise Refusal("statement_depth")
            self.cost[self.scopes[-1]]+=1
            if [self.peek(j) for j in range(3)]==["assert",".","compareArray"]:
                self.i+=3;self.args(depth+1)
                self.asserts+=self.assertion_multiplier
                self.semicolon()
            else:self.assertion()
            self.observable+=1
            return
        return super().statement(top,depth)

    def program(self):
        self.asserts+=1
        count,_=boxed.BaseClosed.program(self)
        if not self.descriptor_uses:raise Refusal("no_descriptor_behavior_witness")
        if not self.observable and not self.guards:raise Refusal("no_descriptor_observation")
        active={""}; pending=[""]
        while pending:
            for f in self.edges[pending.pop()]:
                if f not in active:active.add(f);pending.append(f)
        if not self.guard_scopes<=active:raise Refusal("unreachable_descriptor_guard")
        return count-1,sorted(self.tags)

ERROR_CLASSES={"Error","TypeError","RangeError","ReferenceError","SyntaxError","URIError","EvalError","Test262Error"}


class DescriptorTry(Descriptor):
    new_classes=Descriptor.new_classes|ERROR_CLASSES
    rhs_classes=Descriptor.rhs_classes|ERROR_CLASSES

    def __init__(self,*args):
        super().__init__(*args)
        self.try_depth=0
        self.exceptions=0

    def declaration(self,top,depth):
        if self.peek()!="{":raise Refusal("descriptor_try_block")
        return self.statement(top,depth)

    def statement(self,top,depth):
        if depth>24:raise Refusal("statement_depth")
        if self.take("try"):
            self.cost[self.scopes[-1]]+=1
            self.try_depth+=1;self.control_depth+=1
            self.declaration(False,depth+1)
            self.try_depth-=1
            seen=False
            if self.take("catch"):
                seen=True
                self.locals.append(set())
                if self.take("("):
                    self.declare_name();self.need(")")
                self.declaration(False,depth+1)
                self.locals.pop()
            if self.take("finally"):
                seen=True;self.declaration(False,depth+1)
            self.control_depth-=1
            if not seen:raise Refusal("descriptor_try_missing_handler")
            self.tags.add("descriptor-sealed-try")
            return
        if self.peek()=="throw" and (self.peek(1)!="new" or self.peek(2)!="Test262Error"):
            self.cost[self.scopes[-1]]+=1
            self.i+=1
            if self.newline():raise Refusal("descriptor_throw_line_break")
            if not self.try_depth and not (self.control_depth and self.bound(self.peek())):
                raise Refusal("unproved_descriptor_throw")
            self.expr(depth+1);self.semicolon()
            return
        return super().statement(top,depth)


class DescriptorLegacy(DescriptorTry):
    def atom(self,depth,allow_missing=False):
        head=self.peek()
        if head not in LEGACY_HELPERS or "propertyHelper.js" not in self.includes:
            return super().atom(depth,allow_missing)
        if depth>28:raise Refusal("expression_depth")
        self.cost[self.scopes[-1]]+=1
        self.i+=1
        self.need("(");self.expr(depth+1);self.need(",");self.key(True)
        if head=="verifyEqualTo":
            self.need(",");self.expr(depth+1)
        else:
            self.asserts+=self.assertion_multiplier
        self.need(")")
        self.observable+=1;self.descriptor_uses+=1
        self.tags.add("pinned-legacy-"+head)
        return self.postfix("primitive",depth)


PROTO_METHODS={"create","getPrototypeOf","setPrototypeOf"}
PROTOTYPE_WITNESS=re.compile(rb"\bObject\s*\.\s*(?:create|getPrototypeOf|setPrototypeOf|prototype\b)")


class DescriptorPrototype(DescriptorTry):
    methods=METHODS|PROTO_METHODS
    own_methods=OWN_METHODS|{"isPrototypeOf"}

    def __init__(self,*args):
        super().__init__(*args)
        # Known literal local keys permit exact computed reads/probes without a
        # route to constructor/prototype names. Refuse a name written anywhere
        # outside its sole literal declaration, including ambiguous group writes.
        names={}
        for i,(_,t,_) in enumerate(self.ts):
            if t not in {"var","let","const"} or i+4>=len(self.ts):continue
            k,n,literal,terminator=[self.ts[i+j][1] for j in range(1,5)]
            if n!="=" or terminator not in (";",","):continue
            if self.ts[i+1][0]!="name":continue
            raw=literal[1:-1] if self.ts[i+3][0]=="string" else literal
            if self.ts[i+3][0] not in {"string","number"} or not boxed.ALLOWED_KEY.fullmatch(raw) or raw in boxed.DISALLOWED_KEY:continue
            names.setdefault(k,[]).append(i+1)
        self.constant_keys=set()
        for k,sites in names.items():
            if len(sites)!=1 or self.functions:continue
            if any(token==k and i!=sites[0] and
                    (i+1<len(self.ts) and self.ts[i+1][1] in base.ASSIGN|{"++","--",")"} or
                     i and self.ts[i-1][1] in {"++","--","var","let","const","catch","function"})
                   for i,(_,token,_) in enumerate(self.ts)):continue
            self.constant_keys.add(k)

    def key(self,bracket=False):
        k=self.peek()
        if bracket and k in self.constant_keys and self.bound(k):
            self.i+=1
            self.tags.add("descriptor-immutable-literal-key")
            return k
        return super().key(bracket)

    def atom(self,depth,allow_missing=False):
        if [self.peek(j) for j in range(4)]==["Object",".","prototype","."] and self.peek(4) in self.own_methods and [self.peek(j) for j in (5,6,7)]==[".","call","("]:
            if depth>28:raise Refusal("expression_depth")
            self.cost[self.scopes[-1]]+=1
            method=self.peek(4)
            self.i+=7
            self.args(depth+1)
            self.descriptor_uses+=1
            self.tags.add("descriptor-static-prototype-"+method)
            return self.postfix("primitive",depth)
        if self.peek() in ("Object","Array") and [self.peek(j) for j in (1,2)]==[".","prototype"] and self.peek(3) not in (".","[","(","++","--"):
            self.cost[self.scopes[-1]]+=1
            self.i+=3
            self.descriptor_uses+=1
            self.tags.add("descriptor-Object-prototype-identity")
            return "primordial-prototype"
        return super().atom(depth,allow_missing)


def literal_key(source):
    if len(source)>164:raise Refusal("descriptor_key_limit")
    text=source[1:-1]
    out=[]
    i=0
    while i<len(text):
        ch=text[i]
        i+=1
        if ch!=chr(92):
            out.append(ch);continue
        if i>=len(text):raise Refusal("descriptor_key_escape")
        esc=text[i];i+=1
        if esc in ("'",'"',chr(92)):
            out.append(esc)
        elif esc in "bfnrtv":
            out.append(chr(dict(b=8,f=12,n=10,r=13,t=9,v=11)[esc]))
        elif esc=="0" and (i==len(text) or not text[i].isascii() or not text[i].isdigit()):
            out.append(chr(0))
        elif esc in ("x","u"):
            if esc=="u" and i<len(text) and text[i]=="{":
                close=text.find("}",i+1)
                digits=text[i+1:close] if close>=0 else ""
                i=close+1
                if not re.fullmatch(r"[0-9a-fA-F]{1,6}",digits):raise Refusal("descriptor_key_escape")
            else:
                n=2 if esc=="x" else 4
                digits=text[i:i+n]
                i+=n
                if len(digits)!=n or not re.fullmatch(r"[0-9a-fA-F]+",digits):raise Refusal("descriptor_key_escape")
            n=int(digits,16)
            if n>0x10ffff:raise Refusal("descriptor_key_escape")
            out.append(chr(n))
        else:raise Refusal("descriptor_key_escape")
    return "".join(out)


class DescriptorMax(DescriptorPrototype,DescriptorLegacy):
    def key(self,bracket=False):
        if bracket and self.i<len(self.ts) and self.ts[self.i][0]=="string":
            k=literal_key(self.peek())
            if k in boxed.DISALLOWED_KEY:raise Refusal("descriptor_unsafe_key")
            self.i+=1
            self.tags.add("descriptor-exact-string-key")
            return k
        return super().key(bracket)



VALUE_WITNESS=re.compile(rb"\bObject\s*\.\s*(?:values|entries)\s*\(")

class DescriptorEnumerate(DescriptorMax):
    methods=DescriptorMax.methods|{"values","entries"}

    def postfix(self,value,depth):
        if self.peek()=="." and self.peek(1)=="join" and self.peek(2)=="(" and value!="function":
            self.i+=2
            self.args(depth+1)
            self.tags.add("descriptor-enumeration-joined")
            return "primitive"
        return super().postfix(value,depth)


def classify(raw,profile):
    if not (WITNESS.search(raw) or profile in {"with-legacy","full-data","with-values-entries"} and LEGACY_WITNESS.search(raw) or
            profile in {"with-prototype","full-data","with-values-entries"} and PROTOTYPE_WITNESS.search(raw) or
            profile=="with-values-entries" and VALUE_WITNESS.search(raw)):raise Refusal("no_descriptor_candidate")
    if len(raw)>8150:raise Refusal("source_limit")
    try:
        source=raw.decode()
        m=base.META.search(source)
        if m is None:raise Refusal("metadata_missing")
        meta=yaml.safe_load(m[1])
    except (yaml.YAMLError,UnicodeError):raise Refusal("metadata_invalid")
    if not isinstance(meta,dict) or meta.get("negative"):raise Refusal("metadata_or_negative_outside_scope")
    includes=meta.get("includes") or []
    if (not isinstance(includes,list) or len(set(includes))!=len(includes) or
        set(includes)-ALLOWED_INCLUDE or (profile=="no-helpers" and includes)):
        raise Refusal("descriptor_harness_outside_scope")
    flags=meta.get("flags") or []
    if not isinstance(flags,list) or len(set(flags))!=len(flags):raise Refusal("metadata_invalid")
    flags=[flag for flag in flags if flag!="generated"]
    if flags not in ([],["onlyStrict"],["noStrict"]):raise Refusal("unsupported_test262_flags")
    if re.search(r"""["']use strict["']""",source) or "__zig_test262_phase_start_v16" in source:
        raise Refusal("directive_or_marker_unproved")
    count,tags={"with-legacy":DescriptorLegacy,"with-try":DescriptorTry,"with-prototype":DescriptorPrototype,"full-data":DescriptorMax,"with-values-entries":DescriptorEnumerate}.get(profile,Descriptor)(source,set(includes)).program()
    modes=["strict"] if flags==["onlyStrict"] else (["non_strict"] if flags==["noStrict"] else ["non_strict","strict"])
    return source,count,modes,tags,includes

def digest(raw):return hashlib.sha256(raw).hexdigest()

def helper_sources(repo):
    helpers=array_compare.exact_helpers(repo)
    raw=subprocess.check_output(["git","-C",str(repo),"show",base.PIN+":harness/propertyHelper.js"])
    if digest(raw)!=PROPERTY_HELPER:raise ValueError("pinned propertyHelper.js changed")
    return helpers+[raw.decode()]

def native_case(harness,row):
    if "propertyHelper.js" not in row["includes"]:return base.run_native(harness,row)
    prefix='"use strict";\n' if row["mode"]=="strict" else ""
    p=subprocess.run([str(harness),"--phase-json","--property-helper"],input=(prefix+row["source"]).encode(),
                     capture_output=True,timeout=2,env={"LANG":"C","LC_ALL":"C"})
    if p.returncode or p.stderr or len(p.stdout)>512:
        return dict(error_name="PropertyHelperUnavailable",phase="setup",assertion_failed=False,assertions=0)
    native=json.loads(p.stdout)
    if (set(native)!={"phase","error_name","assertions","assertion_failed"} or
        native["phase"] not in {None,"parse","setup","runtime"} or
        type(native["assertion_failed"]) is not bool or type(native["assertions"]) is not int or
        not 0<=native["assertions"]<=2048):raise ValueError("invalid property helper diagnostic")
    return native

def paired(exe,harness,rows,helpers):
    scope,original=array_compare.install_bridge(helpers)
    try:
        scope["JAVASCRIPT"]=scope["JAVASCRIPT"].replace('event.error?.name || "UnclassifiedError"',
            '(event.error instanceof realm.Test262Error) ? "Test262Error" : (event.error?.name || "UnclassifiedError")')
        for i in range(0,len(rows),85):
            group=rows[i:i+85]
            for row,reference in zip(group,base.run_browser(exe,group),strict=True):
                need=row["syntactic_host_assertions"]
                if (not reference["entered"] or reference["error"] is not None or reference["assertion_failed"] or
                    (need>0 and reference["assertions"]==0)):
                    expectation={"assertions":-1}
                else:expectation={"assertions":reference["assertions"]}
                try:
                    native=native_case(harness,row)
                    result=base.status(native,expectation,True)
                except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):
                    native=None;result="error"
                yield dict({k:v for k,v in row.items() if k!="source"},expectation=expectation,
                           zig=result,chromium=base.status(reference,expectation,False) if reference["entered"] else "not_executed",
                           zig_observed=native,chromium_observed=reference)
    finally:scope["JAVASCRIPT"]=original

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for n in ("repo","output","chromium","harness","prior-ids","sealed-inventory"):
        p.add_argument("--"+n,type=Path,required=n in ("repo","output"))
    p.add_argument("--inventory-only",action="store_true")
    p.add_argument("--verify-controls",action="store_true")
    p.add_argument("--profile",choices=["all","no-helpers","with-try","with-legacy","with-prototype","full-data","with-values-entries"],default="all")
    a=p.parse_args()
    choices=base.inventory(a.repo)
    if len(choices)!=54126:raise ValueError("incorrect fixed Test262 inventory")
    earlier=json.loads(a.sealed_inventory.read_bytes()) if a.sealed_inventory else None
    refused=Counter(earlier["refused"] if earlier else {})
    if earlier:
        if earlier["pin"]!=base.PIN or earlier["profile"]!=a.profile or earlier["attempted_modes"]!=0:
            raise ValueError("wrong earlier census")
        roster=earlier["admitted_details"]
        choices=[(k,oid) for k,oid in choices if k in roster]
        if len(choices)!=len(roster) or any(oid!=roster[k]["blob"] for k,oid in choices):
            raise ValueError("missing earlier admitted path")
    details={};enrolled=[]
    for path,blob,raw in base.all_blobs(a.repo,choices):
        if raw is None:raise ValueError("missing source blob")
        if "_FIXTURE" in path.rsplit("/",1)[-1]:continue
        try:source,count,modes,tags,includes=classify(raw,a.profile)
        except Refusal as e:refused[str(e)]+=1;continue
        details[path]=dict(blob=blob,sha256=digest(raw),modes=modes,tags=tags,includes=includes)
        enrolled.extend(dict(path=path,id=f"{path}#{mode}",source=source,mode=mode,syntactic_host_assertions=count,includes=includes) for mode in modes)
    if earlier and roster!=details:raise ValueError("sealed enrollment changed")
    report=dict(pin=base.PIN,standalone=53832,support=294,tracked=54126,profile=a.profile,
                admitted_files=len(details),enrolled_modes=len(enrolled),attempted_modes=0,
                admitted_details=details,helper_files=sum(bool(x["includes"]) for x in details.values()),refused=dict(refused))
    print(json.dumps({k:report[k] for k in ("admitted_files","helper_files","enrolled_modes","refused")}),flush=True)
    if not a.inventory_only:
        if not a.chromium or not a.harness:p.error("need both engines")
        exe,version,sha=base.chromium_identity(a.chromium,base.CHROMIUM_VERSION)
        if sha!=base.CHROMIUM_SHA:raise ValueError("wrong pinned Chromium build")
        harness=a.harness.resolve()
        base.verify_harness(str(harness))
        exact_helpers=helper_sources(a.repo)
        controls=[]
        if a.verify_controls:
            authored={
                "effective-write-delete-restore": ('var o={}; Object.defineProperty(o,"x",{value:7,writable:true,enumerable:true,configurable:true}); verifyProperty(o,"x",{value:7,writable:true,enumerable:true,configurable:true},{restore:true}); assert.sameValue(o.x,7);', True),
                "effective-destructive-delete": ('var o={x:3}; verifyProperty(o,"x",{configurable:true}); assert.sameValue(o.x,undefined);', True),
                "readonly-not-downgraded": ('var o={}; Object.defineProperty(o,"x",{value:7}); verifyProperty(o,"x",{value:7,writable:false,enumerable:false,configurable:false}); assert.sameValue(o.x,7);', True),
                "false-writable-assertion-rejected": ('var o={}; Object.defineProperty(o,"x",{value:7}); verifyProperty(o,"x",{writable:true});', False),
                "missing-own-descriptor-value": ('var o={}; verifyProperty(o,"x",undefined);', True),
            }
            rows=[]
            for name,(src,success) in authored.items():
                n,_=Descriptor(src,{"propertyHelper.js"}).program()
                for mode in ("strict","non_strict"):
                    rows.append(dict(path=name,id=f"authored:{name}#{mode}",source=src,mode=mode,includes=["propertyHelper.js"],
                                     syntactic_host_assertions=n,expected_pass=success))
            controls=list(paired(exe,harness,rows,exact_helpers))
            for row in controls:
                if row["expected_pass"]:
                    if row["zig"]!=row["chromium"] or row["zig"]!="match":raise ValueError("authored descriptor control failed: "+repr(row))
                elif not (row["zig_observed"]["assertion_failed"] and row["chromium_observed"]["assertion_failed"]):
                    raise ValueError("authored descriptor negative control did not fail assertion: "+repr(row))
        actual=list(paired(exe,harness,enrolled,exact_helpers))
        hits=defaultdict(list)
        for row in actual:hits[row["path"]].append(row)
        good={k for k,xs in hits.items() if len(xs)==len(details[k]["modes"]) and all(x["zig"]==x["chromium"]=="match" for x in xs)}
        prior=set(json.loads(a.prior_ids.read_bytes())) if a.prior_ids else set()
        if a.prior_ids and len(prior)!=2434:raise ValueError("wrong prior verified unique ID set")
        report.update(attempted_modes=len(actual),browser=dict(version=version,sha256=sha),
                      native_sha256=digest(harness.read_bytes()),helper_sha256=PROPERTY_HELPER,
                      authored_controls=controls,counts=base.summary(actual),verified_all_required_modes=len(good),verified_ids=sorted(good),
                      new_ids=sorted(good-prior),unique_new_verified=len(good-prior),results=actual)
        print(json.dumps({k:report[k] for k in ("counts","verified_all_required_modes","unique_new_verified")}),flush=True)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")

if __name__=="__main__":main()
