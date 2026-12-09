"""Inventory eligible stock computed-value WPT variants; never score a rehearsal as parity."""
import argparse
from collections import Counter,defaultdict
from hashlib import sha256
from html.parser import HTMLParser
import importlib.util,json,re,subprocess,sys
from pathlib import Path
spec=importlib.util.spec_from_file_location("specified",Path(__file__).with_name("cssom-exact.py"))
s=importlib.util.module_from_spec(spec);spec.loader.exec_module(s)
from wide_css import verified_bytes,git_blobs,write_json
from wide_css_batch_v16 import seal
Refusal=s.Refusal
COMPUTED="/css/support/computed-testcommon.js"
PIN="8e746258061009f29f6ccdde164241729cf065b0"
HELPERS={k:v for k,v in s.HELPERS.items() if not k.startswith("/css/")}
HELPERS[COMPUTED]=PIN
BASIS=r"[+-]?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)"
SIMPLE_SETUP={"font-size","color","direction","writing-mode","display","background-color","border-style","border-width","outline-style","column-rule-style","font-family","font-weight","line-height"}
SAFE_SETUP_VAL=re.compile(r"[- A-Za-z0-9.,#%]+|rgba?\([- 0-9.,%]+\)")
DECL=re.compile(r"([a-z-]+)\s*:\s*([^;{}]+)")
SELECTOR={"html","body",":root","#target","#container","#parent","#wrapper"}
LAYOUT=re.compile(r"^(?:(?:min-|max-)?(?:width|height|inline-size|block-size)|(?:margin|padding|inset)(?:-|$).*|top|left|right|bottom|transform(?:-|$).*|translate|rotate|scale|perspective(?:-|$).*|grid-template(?:-|$).*|grid-template-areas|line-height|perspective|offset(?:-|$).*)$")
TREE_REQUIRED=re.compile(r"(?:\b(?:attr|anchor|anchor-size|calc-size|sibling-index|sibling-count|env|var)\s*\(|\b(?:lh|rlh|cqw|cqh|cqi|cqb|cqmin|cqmax)\b)",re.I)
RELATIVE=re.compile(rf"(?:{BASIS}\s*(?:em|rem|ex|rex|cap|rcap|ic|ric|ch|rch|vw|vh|vb|vi|vmin|vmax|dvw|dvh|svw|svh|lvw|lvh)|currentcolor|inherit|unset|revert(?:-layer)?)",re.I)
PROP_RE=re.compile(r"[a-z][a-z-]{0,63}\Z")
CORE=set("align-content align-items align-self justify-content justify-items justify-self place-content place-items place-self order flex-direction flex-wrap flex-flow flex-grow flex-shrink flex-basis row-gap column-gap gap position display visibility box-sizing direction writing-mode overflow overflow-x overflow-y overflow-wrap overflow-block overflow-inline user-select appearance resize isolation opacity z-index object-fit text-align text-align-last text-indent text-transform text-wrap text-wrap-mode text-wrap-style white-space white-space-collapse text-spacing-trim text-autospace word-break line-break hyphens hanging-punctuation text-group-align text-justify tab-size color background-color outline-color border-top-color border-left-color border-right-color border-bottom-color text-decoration-color accent-color caret-color column-rule-color text-decoration-line text-decoration-style text-decoration-thickness text-underline-offset text-underline-position text-decoration-skip-ink font-size font-style font-stretch font-weight font-width font-size-adjust font-kerning font-optical-sizing font-variant-caps font-variant-numeric font-variant-ligatures font-variant-east-asian font-variant-position font-variant-alternates font-variant font-synthesis font-synthesis-weight font-synthesis-style font-synthesis-small-caps font-synthesis-position color-scheme forced-color-adjust break-before break-after break-inside caption-side border-collapse table-layout empty-cells pointer-events overscroll-behavior overscroll-behavior-x overscroll-behavior-y touch-action scroll-behavior scrollbar-width scrollbar-color list-style-position list-style-type animation-play-state animation-fill-mode backface-visibility".split())

# Semantics audited for an abstract value query, not shipped implementation.
# These may need unrelated CSS parser/operator families and Chromium can still
# disagree with the upstream expectations. Geometry/used values are separate.
EXTENSION={
 "keyword_or_keyword_tuple":set("alignment-baseline animation-composition animation-direction background-blend-mode baseline-source border-image-repeat box-decoration-break clear clip-rule color-interpolation-filters column-fill column-rule-style column-span dominant-baseline field-sizing float font-variant-emoji hyphenate-character hyphenate-limit-chars hyphenate-limit-lines image-orientation image-rendering interpolate-size mask-composite mask-mode mask-repeat mask-type mix-blend-mode outline-style overflow-anchor overlay reading-flow scroll-initial-target scroll-marker-group scroll-snap-align scroll-snap-stop scroll-snap-type text-box-trim text-combine-upright text-decoration-skip-spaces text-emphasis-position text-emphasis-style text-orientation text-spacing unicode-bidi white-space-trim word-space-transform word-wrap".split()),
 "structured_numeric_or_keywords":set("aspect-ratio baseline-shift block-step-align block-step-insert block-step-round block-step-size block-step box-shadow-blur box-shadow-offset box-shadow-position box-shadow-spread column-count dynamic-range-limit flex-line-count letter-spacing object-position orphans overflow-clip-margin reading-order text-autospace-size text-box vertical-align widows word-spacing zoom".split()),
 "time_or_identifier_lists":set("animation-name animation-range-end animation-range-start transition-delay transition-duration transition-property view-transition-class view-transition-name will-change".split()),
 "color_normalization":set("box-shadow-color flood-color lighting-color".split()),
 "radius_or_symbolic_geometry":set("border-block-end-radius border-block-start-radius border-bottom-radius border-inline-end-radius border-inline-start-radius border-left-radius border-right-radius border-top-radius".split()),
 "font_identifiers_and_lists":set("font-family font-language-override font-palette font-variation-settings".split()),
}

class Fixture(HTMLParser):
    def __init__(self,b):
        super().__init__(convert_charrefs=False)
        self.script=None;self.style=None;self.external=[];self.inline=[];self.setup=[];self.ids=[];self.markup_stack=[];self.doc=0;self.target_parent=None;self.target_tag=None;self.target_ancestry=[]
        if len(b)>65536 or b"\x00" in b:raise Refusal("document_bounds")
        self.feed(b.decode());self.close()
        if self.doc!=1 or self.script is not None or self.style is not None or self.markup_stack or self.ids.count("target")!=1:
            raise Refusal("unproved_target_or_document")
        if len(set(self.ids))!=len(self.ids) or len(set(self.external))!=len(self.external) or not {"/resources/testharness.js",COMPUTED}<=set(self.external):
            raise Refusal("unproved_helper_or_id_sequence")
    def handle_starttag(self,tag,attrs):
        v=dict(attrs)
        if len(v)!=len(attrs) or tag not in s.TAGS|{"style","span"} or self.script is not None or self.style is not None:
            raise Refusal("unproved_markup")
        if tag=="script":
            if set(v)-{"type","src"} or v.get("type","text/javascript")!="text/javascript" or ("src" in v and not v["src"]):
                raise Refusal("script_attributes")
            path=v.get("src");self.script=[path,""]
            if path is None:
                if COMPUTED not in self.external:raise Refusal("helper_order")
            elif self.inline or path not in HELPERS:raise Refusal("unverified_helper")
            else:self.external.append(path)
        elif tag=="style":
            if v and v!={"type":"text/css"}:raise Refusal("style_attributes")
            self.style=""
        elif tag in {"div","span"}:
            if set(v)-{"id","style"} or v.get("id") not in {"target","container","parent","wrapper"}:raise Refusal("unproved_target_structure")
            node=v["id"]; self.ids.append(node)
            if node=="target":
                self.target_parent=self.markup_stack[-1] if self.markup_stack else "body"
                self.target_tag=tag;self.target_ancestry=list(self.markup_stack)
            if v.get("style"):self.setup.append({"selector":"#"+node, "body":v["style"],"inline":True})
            self.markup_stack.append(node)
        elif tag=="meta":
            if v in ({"charset":"utf-8"},{"charset":"UTF-8"}):return
            if set(v)!={"name","content"} or (v["name"] not in s.META and v["name"]!="flags"):raise Refusal("unproved_meta")
        elif tag=="link":
            if set(v)-{"rel","href","title"} or v.get("rel") not in {"author","help","reviewer"} or not v.get("href"):
                raise Refusal("resource_or_unknown_link")
        elif v and not(tag=="html" and set(v)=={"lang"}):raise Refusal("unproved_attrs")
    def handle_endtag(self,tag):
        if tag not in s.TAGS|{"style","span"} or self.style is not None and tag!="style" or self.script is not None and tag!="script":
            raise Refusal("unproved_end_tag")
        if tag=="script":
            if self.script is None:raise Refusal("script_closure")
            src,body=self.script;self.script=None
            if src is None:self.inline.append(body)
            elif body.strip():raise Refusal("external_script_body")
        elif tag=="style":
            if self.style is None:raise Refusal("style_closure")
            self.setup.append({"body":self.style,"inline":False});self.style=None
        elif tag in {"div","span"}:
            if not self.markup_stack:raise Refusal("target_nesting")
            self.markup_stack.pop()
    def handle_startendtag(self,tag,attrs):
        if tag not in {"link","meta"}:raise Refusal("self_closed_nonvoid")
        self.handle_starttag(tag,attrs)
    def handle_decl(self,body):
        if body.lower().strip()!="doctype html":raise Refusal("unproved_doctype")
        self.doc+=1
    def handle_pi(self,body):raise Refusal("processing_instruction")
    def unknown_decl(self,body):raise Refusal("unknown_declaration")
    def handle_data(self,body):
        if self.script is not None:self.script[1]+=body
        elif self.style is not None:self.style+=body

def parse_script(body):
    toks=[];i=0
    while i<len(body):
        t=s.TOKEN.match(body,i)
        if not t:raise Refusal("unproved_js_token")
        v=t[0];i=t.end()
        if not(v.isspace() or v.startswith(("/*","//"))):toks.append(v)
    i=0
    def peek():return toks[i] if i<len(toks) else ""
    def take(want=None):
        nonlocal i
        v=peek()
        if not v or want is not None and want!=v:raise Refusal("unproved_call_shape")
        i+=1;return v
    out=[]
    while peek():
        take("test_computed_value");take("(");prop=s.str_lit(take());take(",");value=s.str_lit(take())
        expect=[value];title=""
        if peek()==",":
            take(",")
            if peek()=="[":
                take("[");expect=[s.str_lit(take())]
                while peek()==",":
                    take(",")
                    if peek()=="]":break
                    expect.append(s.str_lit(take()))
                take("]")
            elif peek() in {"null","undefined"}:take()
            else:expect=[s.str_lit(take()) or value]
            if peek()==",":
                take(",");title=s.str_lit(take())
        if peek()==",":take(",")
        take(")");take(";")
        if not PROP_RE.fullmatch(prop) or any(s.URL.search(v) for v in [value,*expect]):
            raise Refusal("unproved_or_resource_value")
        if len(expect)>12:raise Refusal("serialization_alternatives_limit")
        out.append({"property":prop,"specified":value,"expected":expect,"title":title})
    return out

def static_context(blocks):
    styles=[];deps=set()
    for raw in blocks:
        text=re.sub(r"/\*[\s\S]*?\*/","",raw["body"]).strip()
        if raw["inline"]:rules=[(raw["selector"],text)]
        else:
            rules=[]
            while text:
                m=re.match(r"([^{}]+)\{([^{}]*)\}",text)
                if not m:raise Refusal("nonclosed_author_css")
                rules.append((m[1].strip(),m[2]));text=text[m.end():].strip()
        for selector,body in rules:
            if selector not in SELECTOR:raise Refusal("nonclosed_css_selector")
            for value in body.split(";"):
                if not value.strip():continue
                m=DECL.fullmatch(value.strip())
                if not m:raise Refusal("nonclosed_declaration")
                name,content=m[1],m[2].strip()
                if name not in SIMPLE_SETUP or not SAFE_SETUP_VAL.fullmatch(content):
                    raise Refusal("nonclosed_context_value")
                deps.add(name)
                styles.append({"selector":selector,"property":name,"value":content,"inline":raw["inline"]})
    return styles,sorted(deps)

def classify(raw):
    f=Fixture(raw)
    calls=[c for b in f.inline for c in parse_script(b)]
    if not 1<=len(calls)<=512:raise Refusal("no_complete_calls")
    duplicates={(c["property"],c["specified"],c["title"]) for c in calls}
    if len(calls)!=len(duplicates):raise Refusal("duplicate_test_names")
    props={c["property"] for c in calls}
    out={"calls":calls,"properties":sorted(props),"helpers":f.external,"target_parent":f.target_parent,"target_tag":f.target_tag,"target_ancestry":f.target_ancestry}
    if len(props)!=1:return "multiple_properties_require_state",out
    prop=next(iter(props));texts=[v for c in calls for v in [c["specified"],*c["expected"]]]
    if LAYOUT.match(prop) or prop in {"border-spacing","background-size","stroke-width","stroke-dasharray","stroke-dashoffset"}:
        return "excluded_used_value_or_geometry_scope",out
    if any(TREE_REQUIRED.search(x) for x in texts):return "excluded_tree_environment_or_used_basis",out
    try:style,context=static_context(f.setup)
    except Refusal as e:
        out["context_refusal"]=str(e);return "needs_reviewed_author_context",out
    if any(row["selector"]=="#target" and row["property"]==prop for row in style):
        return "needs_cascade_precedence_state",out
    out.update(setup=style,context_properties=context)
    if prop not in CORE:
        for family,properties in EXTENSION.items():
            if prop in properties:
                out["semantics_family"]=family
                return "secondary_computed_implementation",out
        return "closed_unclassified_property_semantics",out
    specialized=bool(context or any(RELATIVE.search(x) for x in texts))
    return ("priority_contextual_computed" if specialized else "priority_isolated_computed"),out

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("--output",type=Path,required=True);a=p.parse_args()
    d=json.loads(s.INV.read_bytes());blobs=git_blobs(s.TREE);seal(s.INV,blobs)
    sys.path.insert(0,str(s.SOURCE/"tools"));import localpaths
    from manifest.sourcefile import SourceFile
    status=Counter();refused=Counter();roster=[];props=defaultdict(Counter)
    old=json.loads((s.S/"goal-css47/css-progress-v47-successor.json").read_bytes())
    baseline=set(old["verified_urls"])
    if old["wpt_revision"]!=s.REVISION or len(baseline)!=old["verified"] or old["test_inventory"]!=40514:
        raise ValueError("Sealed prior score changed")
    for row in d["files"]:
        path=row["path"]
        if row["type"]!="testharness" or not path.endswith((".html",".htm")):continue
        raw=verified_bytes(s.SOURCE/path,blobs[path])
        if b"test_computed_value" not in raw:continue
        status["witness_sources"]+=1
        try:
            kind,items=SourceFile(str(s.SOURCE),path,"/",hash=blobs[path][1],contents=raw).manifest_items()
            variants=[v.url for v in items]
            if kind!="testharness" or variants!=["/"+path]:raise Refusal("noncanonical_original_variant")
            tier,out=classify(raw)
        except (Refusal,UnicodeError) as e:refused[str(e)]+=1;continue
        status[tier]+=1;props[tier].update(out["properties"])
        roster.append({"id":variants[0],"path":path,"blob":blobs[path][1],"sha256":sha256(raw).hexdigest(),"tier":tier,**out})
    admitted={r["id"] for r in roster if r["tier"].startswith("priority_")}
    secondary={r["id"] for r in roster if r["tier"]=="secondary_computed_implementation"}
    distinct={r["id"] for r in roster}
    if len(distinct)!=len(roster) or (admitted|secondary)&baseline:
        raise ValueError("Unexpected overlap with already verified successor")
    helper_data={p:verified_bytes(s.SOURCE/p[1:],("100644",oid)) for p,oid in HELPERS.items()}
    result={"revision":s.REVISION,"status":"census_only_no_engine_execution","opportunities":len(admitted),
        "secondary_opportunities":len(secondary),
        "total_prior_disjoint_priority_and_secondary":len(admitted|secondary),
        "global_css_variants":40514,"global_testharness_variants":8412,
        "all_complete_helper_variants_classified":len(roster),"counts":status,"refused":refused,"properties_by_tier":props,
        "helper_sha256":{k:sha256(v).hexdigest() for k,v in helper_data.items()},
        "prior_progress_sha256":sha256((s.S/"goal-css47/css-progress-v47-successor.json").read_bytes()).hexdigest(),
        "prior_ids_checked":len(baseline),"results":roster}
    write_json(a.output,result)
    print(json.dumps({k:v for k,v in result.items() if k not in {"results","properties_by_tier"}}))

if __name__=="__main__":main()
