"""Exact pinned WPT CSS Color parsing/computed replay via a closed finite table interpreter."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from html.parser import HTMLParser
import importlib.util
import json
from pathlib import Path
import re
import subprocess

HERE=Path(__file__).resolve().parent
PREV=HERE.parent/"goal-css47"
spec=importlib.util.spec_from_file_location("computed_gate47",PREV/"computed-opportunity.py")
m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
s=m.s
Refusal=s.Refusal
COLOR_HELPER="/css/support/color-testcommon.js"
COMPUTED_HELPER="/css/support/computed-testcommon.js"
PARSING_HELPER="/css/support/parsing-testcommon.js"
s.HELPERS.update({COLOR_HELPER:"3f1cdd2a998b78847e77a84f4876ea0075b571e2",COMPUTED_HELPER:m.PIN})
m.HELPERS.update({COLOR_HELPER:s.HELPERS[COLOR_HELPER]})
STRING=r'''"(?:[^"\\\r\n]|\\[^\r\n])*"|'(?:[^'\\\r\n]|\\[^\r\n])*'|`(?:[^`\\\r\n]|\\[^\r\n])*`'''
TOKEN=re.compile(r"\s+|//[^\r\n]*|/\*[\s\S]*?\*/|"+STRING+r"|[A-Za-z_]\w*|(?:[0-9]+(?:\.[0-9]+)?)|===?|\.\.\.|[.=(),;\[\]{}?:]")
NAME=re.compile(r"[A-Za-z_]\w*\Z")
TEMPLATE=re.compile(r"\$\{([A-Za-z_]\w*)(?:\[([0-9])\])?\}")
COLOR_PROPS={"color","background-color","border-top-color","border-bottom-color","border-right-color","border-left-color",
"border-block-start-color","border-block-end-color","border-inline-start-color","border-inline-end-color","outline-color",
"column-rule-color","text-decoration-color","text-emphasis-color","flood-color","lighting-color","stop-color","-webkit-text-stroke-color","-webkit-text-fill-color"}

def tokens(source):
    out=[];i=0
    while i<len(source):
        t=TOKEN.match(source,i)
        if not t:raise Refusal("unadmitted_JS_token")
        text=t[0];i=t.end()
        if not text.isspace() and not text.startswith(("//","/*")):out.append(text)
    if len(out)>40000:raise Refusal("script_token_limit")
    return out

class Project:
    def __init__(self, tokens, bindings=None, depth=0, width=None):
        self.tokens=tokens;self.at=0;self.depth=depth
        if depth>4:raise Refusal("loop_nesting_limit")
        self.bindings={} if bindings is None else dict(bindings)
        self.rows=[]; self.width=width
    def peek(self):return self.tokens[self.at] if self.at<len(self.tokens) else ""
    def take(self, expected=None):
        t=self.peek()
        if not t or expected is not None and t!=expected:raise Refusal("unexpected_control_or_expression")
        self.at+=1
        return t
    def value(self):
        v=self.take()
        if v.startswith(('"',"'")):return s.str_lit(v)
        if v.startswith("`"):
            value=v[1:-1]
            txt=TEMPLATE.sub(lambda m_:self.interpolate(m_.group(1),m_.group(2)), value)
            if "$" in txt and "${" in txt or "\\" in value:raise Refusal("ambiguous_template")
            return txt
        if v in ("undefined","null"):return None
        if v=="[":
            result=[]
            while self.peek()!="]":
                if self.peek()=="...":
                    self.take("...")
                    other=self.value()
                    if not isinstance(other,list):raise Refusal("unproved_array_spread")
                    result.extend(other)
                else:result.append(self.expr())
                if self.peek()=="]":break
                self.take(",")
            self.take("]")
            if len(result)>1200:raise Refusal("array_limit")
            return result
        if v.isdigit() or re.fullmatch(r"[0-9]+\.[0-9]+",v):return float(v)
        if v not in self.bindings:raise Refusal("unbound_literal_projection")
        value=self.bindings[v]
        if self.peek()=="[":
            self.take("[");index=self.take();self.take("]")
            if not index.isdigit() or not isinstance(value,list):raise Refusal("unproved_array_index")
            index=int(index)
            value=value[index] if index<len(value) else None
        return value
    def expr(self):
        a=self.value()
        if self.peek() in ("==","==="):
            self.take();b=self.value()
            if not isinstance(a,str) or not isinstance(b,str):raise Refusal("nonstring_equality")
            a=a==b
        if self.peek()=="?":
            self.take("?");yes=self.value();self.take(":");no=self.value()
            return yes if a else no
        return a
    def interpolate(self,name,index):
        if name not in self.bindings:raise Refusal("unbound_template")
        v=self.bindings[name]
        if index is not None:
            if not isinstance(v,list):raise Refusal("unproved_template_row")
            k=int(index);v=v[k] if k<len(v) else "undefined"
        if not isinstance(v,str):raise Refusal("nonstring_template")
        return v
    def project(self):
        while self.peek():
            fn=self.take()
            if fn=="document":
                if self.depth: raise Refusal("conditional_geometry_mutation")
                for t in (".","getElementById","("):self.take(t)
                if s.str_lit(self.take())!="container":raise Refusal("unknown_container_mutation")
                for t in (")",".","style",".","width","="):self.take(t)
                v=s.str_lit(self.take());self.take(";")
                if not re.fullmatch(r"[0-9]{1,4}px",v):raise Refusal("width_is_not_definite_pixels")
                self.width=v[:-2]
            elif fn=="for":
                self.take("(");self.take("const");binding=self.take();self.take("of");items=self.value()
                self.take(")");self.take("{");level=1;begin=self.at
                while level:
                    token=self.take()
                    level+=(token=="{")-(token=="}")
                end=self.at-1
                if not NAME.fullmatch(binding) or not isinstance(items,list):raise Refusal("nonfinite_loop")
                for item in items:
                    nested=Project(self.tokens[begin:end],{**self.bindings,binding:item},self.depth+1,self.width)
                    self.rows.extend(nested.project())
            elif fn in ("const","tests"):
                name=self.take() if fn=="const" else "tests"
                if not NAME.fullmatch(name) or name in self.bindings:raise Refusal("duplicate_binding")
                self.take("=");self.bindings[name]=self.expr();self.take(";")
            else:
                fuzzy=fn in ("fuzzy_test_valid_color","fuzzy_test_computed_color")
                computed=fn in ("test_computed_value","fuzzy_test_computed_color")
                valid=fn!="test_invalid_value"
                if not fuzzy and fn not in ("test_valid_value","test_invalid_value","test_computed_value"):
                    raise Refusal("unadmitted_statement_or_projection")
                self.take("(");args=[]
                for _ in range(5):
                    args.append(self.expr())
                    if self.peek()==")":break
                    self.take(",")
                self.take(")");
                if self.peek()==";":self.take(";")
                if fuzzy:args.insert(0,"color")
                if len(args)<2:raise Refusal("too_few_helper_arguments")
                prop,value,*other=args
                if prop not in COLOR_PROPS or not isinstance(value,str) or s.URL.search(value):raise Refusal("unsupported_color_property_or_resource")
                expected=other[0] if other and other[0] is not None else value
                expected=expected if isinstance(expected,list) else [expected]
                if not all(isinstance(v,str) and not s.URL.search(v) for v in expected):raise Refusal("unsupported_expected_set")
                if fuzzy:
                    eps=other[1] if len(other)>1 else None
                    if eps is not None and not isinstance(eps,float):raise Refusal("unproved_tolerance")
                    eps=eps or .01
                    title=other[2] if len(other)>2 else None
                else:
                    eps=None
                    title=other[1] if len(other)>1 else None
                if title is not None and not isinstance(title,str):raise Refusal("unproved_title")
                self.rows.append(dict(property=prop,value=value,accepted=valid,expected=expected if valid else [],
                                      mode="computed" if computed else "specified",epsilon=eps,title=title or "",width=self.width))
            if len(self.rows)>1200:raise Refusal("fixture_assertion_limit")
        return self.rows

def expected_name(row):
    if row["mode"]=="computed":
        return f"Property {row['property']} value '{row['value']}'"+(" "+row["title"] if row["title"] else "")
    return ORIGINAL_NAME(row)
ORIGINAL_NAME=s.expected_name

def context(f):
    m.SIMPLE_SETUP.update({"container-type"})
    m.DECL=re.compile(r"((?:--)?[a-z-]+)\s*:\s*([^;{}]+)")
    m.SIMPLE_SETUP.update(re.findall(r"(?m)^\s*(--[a-z][a-z-]+)\s*:", " ".join(x["body"] for x in f.setup)))
    declarations,_=m.static_context(f.setup)
    ancestors=[":root","html","body", *("#"+x for x in f.target_ancestry)] if hasattr(f,"target_ancestry") else ["html","body"]
    parent=""
    font="16"; variables={}; inline_container=False
    for selector in ancestors:
        for decl in declarations:
            if decl["selector"]!=selector:continue
            value=decl["value"]
            if decl["property"].startswith("--"):
                if selector not in {"html",":root","body"} or not re.fullmatch(r"[+-]?[0-9]{1,6}",value):
                    raise Refusal("unsupported_variable_context")
                variables[decl["property"]]=value
            elif decl["property"]=="container-type" and selector=="#container" and value=="inline-size":
                inline_container=True
            elif decl["property"]=="color":parent=value
            elif decl["property"]=="font-size" and re.fullmatch(r"[0-9]+px",value):font=value[:-2]
            else:raise Refusal("complex_inherited_context")
    for decl in declarations:
        if decl["selector"]=="#target" and decl["property"]=="font-size" and re.fullmatch(r"[0-9]+px",decl["value"]):font=decl["value"][:-2]
        elif decl["selector"]=="#target":raise Refusal("complex_target_context")
    # Browser runs in the standard light profile. The author setup accepted
    # above excludes color-scheme/forced colors/high-contrast overrides.
    return dict(current=parent or "black",font=font,scheme="light",inline_container=inline_container,variables=variables)
class BoundedFixture(m.Fixture):
    """Same markup grammar and byte attestation, larger finite tables."""
    def __init__(self, data, helper):
        HTMLParser.__init__(self, convert_charrefs=False)
        self.script=None;self.style=None;self.external=[];self.inline=[];self.setup=[];self.ids=[];self.markup_stack=[];self.doc=0;self.target_parent=None;self.target_tag=None;self.target_ancestry=[]
        if len(data) > 131072 or b"\x00" in data:
            raise Refusal("document_bounds")
        previous = m.COMPUTED
        m.COMPUTED = helper
        m.HELPERS[PARSING_HELPER] = s.HELPERS[PARSING_HELPER]
        try:
            self.feed(data.decode())
            self.close()
        finally:
            m.COMPUTED = previous
        if self.doc != 1 or self.script is not None or self.style is not None or self.markup_stack or self.ids.count("target") > 1:
            raise Refusal("unproved_target_or_document")
        if len(set(self.ids)) != len(self.ids) or len(set(self.external)) != len(self.external) or not {"/resources/testharness.js",helper} <= set(self.external):
            raise Refusal("unproved_helper_or_id_sequence")

def candidates():
    blobs=s.git_blobs(s.TREE);s.seal(s.INV,blobs)
    inventory=json.loads(s.INV.read_text())
    from manifest.sourcefile import SourceFile
    rows=[];exclude=[]
    for rec in inventory["files"]:
        path=rec["path"]
        if rec["type"]!="testharness" or not path.startswith("css/css-color/") or not path.endswith(".html"):continue
        raw=s.verified_bytes(s.SOURCE/path,blobs[path])
        try:
            if COMPUTED_HELPER.encode() in raw and PARSING_HELPER.encode() not in raw:
                f=BoundedFixture(raw,COMPUTED_HELPER);scripts=f.inline;helpers=f.external;ctx=context(f)
            elif PARSING_HELPER.encode() in raw and COMPUTED_HELPER.encode() not in raw:
                f=BoundedFixture(raw,PARSING_HELPER);scripts=f.inline;helpers=f.external;ctx={}
                if any(s.URL.search(x["body"]) or "@" in x["body"] for x in f.setup): raise Refusal("specified_setup_resource")
            else:raise Refusal("outside_single_color_helper_suite")
            mode="computed" if COMPUTED_HELPER in helpers else "specified"
            calls=[row for script in scripts for row in Project(tokens(script)).project()]
            # A context fixture admitted by m.Fixture is still explicitly
            # disqualified if any JS statement escapes the finite table grammar.
            if any(c["width"] is not None for c in calls) and not ctx.get("inline_container"):
                raise Refusal("width_mutation_without_inline_containment")
            if not calls or any(c["mode"]!=mode for c in calls):
                raise Refusal("mixed_or_empty_call_roster")
            if len({expected_name(c) for c in calls})!=len(calls):raise Refusal("duplicate_case_name")
            kind,variants=SourceFile(str(s.SOURCE),path,"/",hash=blobs[path][1],contents=raw).manifest_items()
            if kind!="testharness" or [v.url for v in variants]!=["/"+path]:raise Refusal("not_single_official_variant")
            rows.append(dict(id="/"+path,path=path,blob=blobs[path][1],sha256=sha256(raw).hexdigest(),
                             helpers=helpers,calls=calls,context=ctx))
        except (Refusal,UnicodeError) as e:
            exclude.append(dict(path=path,blob=blobs[path][1],reason=str(e)))
    return rows,exclude

def fuzzy(a,b,eps):
    if re.sub(r"[0-9.]","",a)!=re.sub(r"[0-9.]","",b):return False
    def parts(s_):
        numbers=[]
        for word in re.split(r"[ (,]",s_):
            match=re.match(r"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?",word)
            if match:numbers.append(float(match[0]))
        return numbers
    x,y=parts(a),parts(b)
    return len(x)==len(y) and all(abs(v-w)<=eps for v,w in zip(x,y))
def assess(row,observed):
    status=observed.get("status")
    if status=="unsupported":return "unsupported"
    if not row["accepted"]:return "pass" if status=="invalid" else "mismatch"
    if status!="valid":return "mismatch"
    raw=observed["serialized"]
    return "pass" if any(raw==v or (row["epsilon"] and fuzzy(raw,v,row["epsilon"])) for v in row["expected"]) else "mismatch"
def observe(binary,row,ctx):
    payload=[row["mode"],row["value"]]
    if row["mode"]=="computed":
        payload.extend((ctx["current"],ctx["font"],ctx["scheme"],row["width"] or ""))
        for key,value in ctx["variables"].items():payload.extend((key,value))
    cp=subprocess.run([binary],input="\0".join(payload).encode(),capture_output=True,timeout=5)
    if cp.returncode or cp.stderr:return dict(status="native_error",exit=cp.returncode)
    return json.loads(cp.stdout)

def main():
    import sys
    sys.path.insert(0,str(s.SOURCE/"tools"))
    import localpaths
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native",required=True,type=Path);p.add_argument("--output",required=True,type=Path)
    p.add_argument("--chromium",type=Path);p.add_argument("--details",action="store_true")
    a=p.parse_args()
    x=a.native.resolve()
    rows,excluded=candidates()
    if not rows:raise ValueError("empty color cohort")
    reference={}
    with ThreadPoolExecutor(4) as pool:
        for row in rows:
            observed=list(pool.map(lambda call:observe(x,call,row["context"]),row["calls"]))
            statuses=[assess(c,o) for c,o in zip(row["calls"],observed,strict=True)]
            row.update(native_counts=dict(Counter(statuses)),native_complete=all(v=="pass" for v in statuses),
                       observations=observed, statuses=statuses)
            print(Path(row["path"]).name,row["native_counts"],flush=True)
            if a.details:
                for c,o,status in zip(row["calls"],observed,statuses,strict=True):
                    if status!="pass":print("  ",status,c["value"],c["expected"],o,flush=True)
    passing=[row for row in rows if row["native_complete"]]
    if a.chromium:
        if sha256(a.chromium.read_bytes()).hexdigest()!=s.CHROME:raise ValueError("wrong Chromium pin")
        s.expected_name=expected_name
        reference=s.chromium_run(a.chromium.resolve(),passing,[])
    for row in rows:
        row["chromium"]=reference.get(row["id"],{"status":"not_executed"})
        row["paired"]=row["native_complete"] and row["chromium"]["status"]=="match"
    summary=dict(revision=s.REVISION,denominator=40514,chromium_sha256=s.CHROME,
                 native_sha256=sha256(x.read_bytes()).hexdigest(),enrolled=len(rows),excluded=excluded,
                 native_complete=len(passing),paired=sum(r["paired"] for r in rows),verified_urls=[r["id"] for r in rows if r["paired"]],results=rows)
    s.write_json(a.output,summary)
    print({k:summary[k] for k in ["enrolled","native_complete","paired","verified_urls"]},flush=True)

if __name__=="__main__":main()
