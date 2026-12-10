"""Project exact, reviewed CSSOM token-test assertions through native APIs."""
import argparse
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess

MEDIA={
    "MediaList-parsing.html":"3c0e8dade0a9c6293ba2dff2e33fe64d5950b1c9",
    "MediaList.html":"8308ee89e4bacea93d438bb85a2481c590a8dfb8",
    "medialist-appendmedium-parse-single-and-dedup.html":"ac7f36b0192e4125a81e32f1c846a962f776a2c8",
    "medialist-deletemedium-parse-and-remove-all.html":"441325afdefcfbec917bd74b11959e51a7ec8b08",
    "medialist-interfaces-001.html":"f436177fb8ec210d878418883d7876f64d1c45df",
    "medialist-interfaces-002.html":"0d2ca2e9c71d1a87e7240b77768709995e165395",
    "medialist-interfaces-004.html":"7cbea37cba421bbf13887322cc48b72a8e04cdc8",
}
DECL={
    "cssstyledeclaration-all-shorthand.html":"4c8ffe242cfaff52172bb4029fd87349cf262a41",
    "cssstyledeclaration-csstext-final-delimiter.html":"01b0a32c3fe2739f70377d7673b54a5fa7c50d61",
    "cssstyledeclaration-csstext-important.html":"c12faf63a435903c908e8d0ecc6af5be94b8ab02",
    "cssstyledeclaration-removeProperty-all.html":"42a7edcb609e602239cffadcf2cdef40c7f933aa",
    "serialization-CSSDeclaration-with-important.html":"804885a74a17f23e18f4c073099c26b2e9f80532",
    "setproperty-null-undefined.html":"3de142c0b46dde2722bcf18386c6ca9154372488",
    "style-set-custom-property.html":"07fb1aca4a643e68ed13272d415a97ed0f517ab5",
    "cssom-cssText-serialize.html":"27479f026df6b9b2b419f86fcdc0da001ffcbe5b",
    "cssom-cssstyledeclaration-set.html":"1fb7ccd32499bb5ee55ce49e1189d6f073212a30",
}
ROSTERS={
    "CSSKeyframesRule-appendRule-invalid.html":"e2fdee1ba1a80e7d9003336fbfed324d5b05c893",
    "CSSKeyframesRule-appendRule-multiple.html":"027f921a86b9e80464bc5330c1d67841c6408c95",
    "CSSKeyframesRule-deleteRule-detach.html":"d29f8e8f6ec1210eaca93d015f5839114d30d8fe",
    "CSSKeyframesRule-indexed-getter.html":"d56021af125b71b10bc19ba0ebf86950006448f3",
}
EXPANDED={
    "style-set-cssText.html":"55b34c61c76a02329edf60b902b8795a79b75298",
    "CSSKeyframeRule.html":"3f6d1821867ae42dc2e486597621fb079268e2c0",
    "CSSKeyframesRule.html":"7d9f8d39143ef24c8987e7258f45cb2dad2d98c2",
    "cssom-setProperty-shorthand.html":"4c0f9a2f9392bd8e85c2d092db382fcc0cc06c2e",
    "cssstyledeclaration-setter-logical.html":"13d68e9a70229861dc1109972caa541147adb859",
    "cssstyledeclaration-setter-declarations.html":"e66466e7a11b7883f9ad9de84d9cedc27ac3ea61",
}
FIXTURES={
    **ROSTERS,
    **DECL,
    **MEDIA,
    "escape.html":"be2432599b121d6533cc3473656f297f85366d39",
    "selectorSerialize.html":"ab4855181617a47e96d3d685504b300513b89fb5",
    "CSSStyleRule-selectorText-setter.html":"1876b2569b1fbd45244894c57d39c1939aa57f89",
    "CSSKeyframeRule-keyText.html":"b778dadf3c1b67a076fa3d09738fd5a71d01eae3",
    "CSSKeyframeRule-keyText-edge-cases.html":"7a6a97b104bbf52a9ddba302557683d8d82be069",
}
HELPERS={
    "/resources/testharness.js":"dd841a084662637b32b7f064b1816ab0b35f89d1",
    "/resources/testharnessreport.js":"405a2d8b06f00fe8292e0e9d5b917e193cfd416c",
}
J=r'''(?:"(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*')'''
STR=re.compile(J)
COMMENT=re.compile(J+r"|\x60(?:[^\x60\\]|\\.)*\x60|//[^\r\n]*|/\*[\s\S]*?\*/")
GROUP=re.compile(r"\btest\((?:\s*function\s*\(\s*\)|\s*\(\s*(?:t\s*)?\)\s*=>|\s*t\s*=>)\s*\{(.*?)\},\s*("+J+r")\)\s*;?",re.S)

def decode(raw):
    assert STR.fullmatch(raw),raw
    def escaped(m):
        q=m[0][1:]
        if q[0]=="x": return chr(int(q[1:],16))
        if q[0]=="u": return chr(int(q[2:-1] if q[1]=="{" else q[1:],16))
        return { "0":"\0","n":"\n","r":"\r","t":"\t","b":"\b","f":"\f","v":"\v" }.get(q,q)
    return re.sub(r"\\(?:u\{[a-fA-F0-9]+\}|u[a-fA-F0-9]{4}|x[a-fA-F0-9]{2}|.)",escaped,raw[1:-1],flags=re.S)

def units(s):
    v=s.encode("utf-16-le","surrogatepass")
    return [int.from_bytes(v[i:i+2],"little") for i in range(0,len(v),2)]

def groups(raw, fallback=False):
    scripts=re.findall(r"<script\b([^>]*)>(.*?)</script>",raw,re.I|re.S)
    src_pat=r'^\s*src\s*=\s*"?([^"\s]+)"?(?:\s+type="text/javascript")?\s*$'
    external=[]
    local=[]
    for attrs,body in scripts:
        m=re.fullmatch(src_pat,attrs)
        if m and not body.strip():
            external.append(m[1])
        else:
            assert attrs.strip() in {"",'type="text/javascript"'} and body.strip()
            local.append(body)
    assert external==list(HELPERS) and 1<=len(local)<=2
    body=COMMENT.sub(lambda m:" " if m[0].startswith(("//","/*")) else m[0],"\n".join(local))
    tests=[ (decode(name),code) for code,name in GROUP.findall(body) ]
    if not tests:
        anonymous=re.findall(r"\btest\((?:\s*function\s*\(\s*\)|\s*\(\s*\)\s*=>)\s*\{(.*?)\}\s*\)\s*;?",body,re.S)
        if not anonymous and fallback: return [],body
        assert anonymous
        title=re.search(r"<title>\s*(.*?)\s*</title>",raw,re.S)[1]
        tests=[(title if i==0 else f"{title} {i}",code) for i,code in enumerate(anonymous)]
    return tests, body

def step(req, **wanted):
    return dict(request=req,expected=dict(status="valid",**wanted))

def rejected(req, status="invalid", **wanted):
    return dict(request=req,expected=dict(status=status,**wanted))

def escape_steps(code):
    if "CSS.escape.length" in code:
        assert re.fullmatch(r"\s*assert_equals\(CSS\.escape\.length, 1\);\s*assert_throws_js\(TypeError, function\(\) \{ CSS\.escape\(\); \}\);\s*",code)
        return [step({"op":"escape","kind":"arity"},arity=1),rejected({"op":"escape","kind":"missing"},"TypeError")]
    pattern=re.compile(r"\s*assert_equals\(CSS\.escape\(("+J+r"|true|false|null|undefined|-?\d+)\),\s*("+J+r")(?:,\s*"+J+r")?\);")
    rows=[]
    at=0
    while code[at:].strip():
        m=pattern.match(code,at)
        assert m,repr(code[at:])
        token,want=m.groups()
        req={"op":"escape"}
        if STR.fullmatch(token): req.update(kind="string",string_units=units(decode(token)))
        elif token in {"true","false"}: req.update(kind="boolean",boolean=token=="true")
        elif token in {"null","undefined"}: req.update(kind=token)
        else: req.update(kind="integer",integer=int(token))
        rows.append(step(req,units=units(decode(want))))
        at=m.end()
    return rows

def selector_steps(code, body):
    pattern=r"assert_selector_serializes_to\s*\(\s*(\w+\s*\+\s*)?("+J+r"),\s*("+J+r")\s*\)\s*;"
    association=dict((name,decode(s)) for name,s in re.findall(r"\bconst (\w+) = ("+J+r");",body))
    calls=re.findall(pattern,code)
    if not calls:
        invoke=re.fullmatch(r"\s*run_tests_on_anplusb_selector\(("+J+r")\);\s*",code)
        assert invoke,code
        stub=re.search(r"\bfunction run_tests_on_anplusb_selector\(source\)\s*\{(.*?)\}",body,re.S)[1]
        inner=r"assert_selector_serializes_to\(source \+ ("+J+r"), source \+ ("+J+r")\);"
        calls=[("",json.dumps(decode(invoke[1])+decode(src)),json.dumps(decode(invoke[1])+decode(want))) for src,want in re.findall(inner,stub)]
        assert len(calls)==9 and re.sub(inner,"",stub).strip()==""
    else:
        assert not re.sub(pattern,"",code).strip(),code
    return [step({"op":"selector","text":(association[prefix.split()[0]] if prefix else "")+decode(src)},text=decode(want)) for prefix,src,want in calls]

def selector_set_steps(code, raw):
    style=re.search(r"<style>\s*(\w+)\s*\{\s*([a-z-]+):\s*([a-z-]+)\s*\}\s*</style>",raw)
    assert style
    first,name,value=style.groups()
    versions=[decode(q) for q in re.findall(r"rule\.selectorText = ("+J+r");",code)]
    refs=re.findall(r"assert_equals\(rule\.(selectorText|cssText), ("+J+r")\);",code)
    assert len(refs)==1 and len(versions)<=2
    check,want=refs[0]; want=decode(want)
    req=dict(op="selector",text=versions[-1] if versions else first)
    if len(versions)==2:
        req["before"]=versions[0]
        return [rejected(req,text=want)]
    if check=="cssText":
        return [step(dict(req,property=name,value=value),css_text=want)]
    return [step(req,text=want)]

def get_keyframe_offsets(raw):
    style=re.search(r"<style>\s*@keyframes \w+\s*\{(.*)\}\s*</style>",raw,re.S)[1]
    rule=r"\s*([^{}]+?)\s*\{\s*opacity\s*:\s*\d(?:\.\d+)?\s*\}"
    names=re.findall(rule,style)
    assert not re.sub(rule,"",style).strip() and names
    return names

def keyframe_steps(code, raw, edge):
    assignment=(r"rule\.keyText" if edge else r"rules\[(\d+)\]\.keyText")+r" = ("+J+r");"
    writes=re.findall(assignment,code)
    text_asserts=re.findall(r"assert_equals\((?:result|rule|r|rules\[(\d+)\])\.keyText, ("+J+r")(?:, "+J+r")?\);",code)
    if not edge:
        assert len(text_asserts)==1
        index,want=text_asserts[0]
        want=decode(want)
        if not writes:
            return [step({"op":"keyframes","text":get_keyframe_offsets(raw)[int(index)]},text=want)]
        assert all(i==index for i,_ in writes)
        if len(writes)==1:
            return [step({"op":"keyframes","text":decode(writes[0][1])},text=want)]
        assert len(writes)==2 and 'assert_throws_dom("SyntaxError"' in code
        return [rejected({"op":"keyframes","text":decode(writes[1][1]),"before":decode(writes[0][1])},text=want)]
    attempt=re.findall(r"const result = setAndObserve\(("+J+r")\);",code)
    if attempt:
        assert len(attempt)==len(writes)==1
        before=decode(writes[0])
        req=dict(op="keyframes",text=decode(attempt[0]),before=before)
        if "assert_true(" in code:
            assert not text_asserts and f'result.threw || result.keyText === "{before}"' in code
            return [rejected(req,text=before)]
        assert "assert_false(result.threw," in code and len(text_asserts)==1
        return [step(req,text=decode(text_asserts[0][1]))]
    if not writes:
        parsed=re.search(r"style\.textContent = "+J,code)
        assert parsed and len(text_asserts)==1
        style=decode(parsed[0].split(" = ",1)[1])
        offset=get_keyframe_offsets("<style>"+style+"</style>")
        assert len(offset)==1
        return [step(dict(op="keyframes",text=offset[0]),text=decode(text_asserts[0][1]))]
    assert len(writes)==len(text_asserts)==1
    return [step(dict(op="keyframes",text=decode(writes[0])),text=decode(text_asserts[0][1]))]

def media_steps(code, body, raw, filename):
    base_media=""
    style=re.search(r"<style[^>]*>\s*@media\s+([^{]+)\s*\{",raw,re.I)
    if style: base_media=style[1].strip()
    setup=re.search(r"styleElement\.media\s*=\s*("+J+r")\s*;",body)
    if setup:
        assert filename=="medialist-interfaces-001.html" and not base_media
        base_media=decode(setup[1])
    actions=[dict(action="set",value=base_media)] if base_media else []
    prefix=r"(?:rule\.media|mediaList|media_list|media)"
    method=r"(appendMedium|deleteMedium)"
    arg=r"("+J+r")?"
    equal=r"assert_equals\("+prefix+r"(?:\.(mediaText|length|toString\(\)|item\((\d+)\))|\[(\d+)\])\s*,\s*("+J+r"|\d+|null|undefined)(?:,\s*"+J+r")?\);"
    exception=r"assert_throws_(?:js\((TypeError)|dom\(("+J+r"))\s*,\s*(?:function\(\)|\(\)\s*=>)\s*\{?\s*"+prefix+r"\."+method+r"\("+arg+r"\)\s*;?\s*\}?\s*\);"
    change=prefix+r"\."+method+r"\("+arg+r"\);"
    assign=r"(?:rule\.media|"+prefix+r"\.mediaText)\s*=\s*("+J+r"|null);"
    setup_regex=r"(?:(?:var\s+)?(?:mediaList|media_list)\s*=\s*(?:freshMediaList|setup)\(\)|setup\(\));"
    binding=r"var\s+(?:media\s*=\s*document\.styleSheets\[0\]\.cssRules\[0\]\.media|rule\s*=\s*document\.styleSheets\[0\]\.cssRules\[0\]);"
    patterns=[(name,re.compile(r"\s*"+pat)) for name,pat in (("equal",equal),("exception",exception),("change",change),("assign",assign),("setup",setup_regex),("binding",binding))]
    rows=[]
    at=0
    while code[at:].strip():
        for kind,pattern in patterns:
            m=pattern.match(code,at)
            if m:break
        else: raise ValueError("unprojected media operation: "+repr(code[at:]))
        at=m.end()
        if kind=="equal":
            what,item,idx,want=m.groups()
            query=dict(op="media",actions=list(actions))
            serialized=decode(want) if STR.fullmatch(want) else None if want in {"null","undefined"} else int(want)
            if item or idx:
                query.update(index=int(item or idx),indexed=bool(idx))
                rows.append(step(query,item=serialized,indexed_missing=want=="undefined"))
            else:
                rows.append(step(query,**({"count":serialized} if what=="length" else {"text":serialized})))
        elif kind=="exception":
            type_error,dom,operation,value=m.groups()
            verb={"deleteMedium":"remove","appendMedium":"append"}[operation]
            req=dict(op="media",actions=actions+[dict(action=verb,value=decode(value) if value else None)])
            rows.append(rejected(req,type_error or decode(dom)))
        elif kind=="change":
            operation,value=m.groups()
            actions.append(dict(action={"deleteMedium":"remove","appendMedium":"append"}[operation],value=decode(value) if value else None))
        elif kind=="assign":
            value=m[1]
            actions.append(dict(action="set",value=None if value=="null" else decode(value)))
        elif kind=="setup":
            actions=[dict(action="set",value=base_media)] if base_media else []
        else:
            assert kind=="binding"
    return rows

def declaration_steps(code, raw, filename):
    vals=r"("+J+r"|[0-9]+|undefined|null)"
    var=r"(?:div\.style|style)"
    set_call=var+r"\.setProperty\(("+J+r"),\s*"+vals+r"(?:,\s*"+vals+r")?\);"
    remove=var+r"\.removeProperty\(("+J+r")\);"
    assignment=var+r"\.([a-z][A-Za-z0-9]*)\s*=\s*"+vals+r";"
    const_style=re.compile(r'''(?:(?:var|let|const) style = (?:document\.(?:getElementById\('[A-Za-z]+'\)|createElement\("[a-z]+"\))|sheet\.cssRules\[0\])\.style;)''')
    setup=r"const div = document\.getElementById\(\"div\"\);|const sheet = new CSSStyleSheet\(\);|t\.add_cleanup\(\(\) => \{ style\.cssText = \"\"; \}\s*\);|"+const_style.pattern
    insert_rule=r"sheet\.insertRule\(("+J+r")\);"
    locator=r"document\.querySelector\(('#[A-Za-z]+')\)\.style\.cssText"
    loc_set=locator+r"\s*=\s*("+J+r");"
    loc_get=r"var css_style = "+locator+r";"
    assertion=(r"assert_equals\("+
        r"(?:css_style|"+var+r"\.(?:getProperty(Value|Priority)\(("+J+r")\)|item\((\d+)\)|(cssText|length|[a-z][A-Za-z0-9]*)))"+
        r"\s*,\s*"+vals+r"(?:,\s*"+J+r")?\);")
    patterns=[(name,re.compile(r"\s*(?:"+pat+r")")) for name,pat in
              (("assert",assertion),("call",set_call),("remove",remove),("assignment",assignment),
               ("setup",setup),("insert",insert_rule),("loc_set",loc_set),("loc_get",loc_get))]
    def jsarg(q, priority=False):
        if q is None or q=="null" or priority and q=="undefined": return ""
        if STR.fullmatch(q): return decode(q)
        return q
    def css_name(q): return re.sub(r"[A-Z]",lambda m:"-"+m[0].lower(),q)
    rows=[]
    actions=[]
    loc={}
    for m in re.finditer(r'<div id="([A-Za-z]+)"(?: style="([^"]*)")?>',raw):
        loc[m[1]]=[dict(action="text",value=m[2])] if m[2] else []
    local=None
    at=0
    while code[at:].strip():
        for kind,pattern in patterns:
            m=pattern.match(code,at)
            if m: break
        else: raise ValueError("unprojected declaration operation: "+repr(code[at:]))
        at=m.end()
        if kind=="assert":
            mode,name,index,field,want=m.groups()
            want=decode(want) if STR.fullmatch(want) else int(want)
            req=dict(op="declarations",decl_actions=list(actions if local is None else loc[local]))
            if mode:
                req.update(property=decode(name))
                rows.append(step(req,**{"text" if mode=="Value" else "priority":want}))
            elif index:
                req.update(index=int(index))
                rows.append(step(req,item=want))
            elif field=="length":
                rows.append(step(req,count=want))
            elif field in {"cssText",None}:
                req.update(serialization=True)
                rows.append(step(req,css_text=want))
            else:
                req.update(property=css_name(field))
                rows.append(step(req,text=want))
        elif kind=="call":
            name,value,priority=m.groups()
            actions.append(dict(action="set",property=decode(name),value=jsarg(value),priority=jsarg(priority,True)))
        elif kind=="remove":
            actions.append(dict(action="remove",property=decode(m[1])))
        elif kind=="assignment":
            field,value=m.groups()
            if field=="cssText": actions.append(dict(action="text",value=jsarg(value)))
            else: actions.append(dict(action="set",property=css_name(field),value=jsarg(value)))
        elif kind=="insert":
            actions.append(dict(action="rule",value=decode(m[1])))
        elif kind=="loc_set":
            name,value=m.groups()
            loc[decode(name)[1:]].append(dict(action="text",value=decode(value)))
        elif kind=="loc_get":
            local=decode(m[1])[1:]
            assert local in loc
        else: assert kind=="setup"
    return rows

def roster_steps(code, body, raw):
    style=re.search(r"<style>\s*(@keyframes.*?)\s*</style>",raw,re.S)
    helper=re.search(r"\bstyle\.textContent = ("+J+r");",body)
    inline=re.search(r"\bsheet\.replaceSync\(("+J+r")\);",code)
    candidates=[style[1] if style else None,decode(helper[1]) if helper else None,decode(inline[1]) if inline else None]
    assert sum(src is not None for src in candidates)==1
    source=next(src for src in candidates if src is not None)
    roster=[]
    captures={}
    obj=r"(?:rule|keyframes|keyframesRule)"
    captured=r"(\w+)"
    position=r"\[(-?\d+)\]"
    attr=r"\.(keyText|parentRule|parentStyleSheet)"
    val=r"("+J+r"|\d+|null|undefined|keyframes|style\.sheet)"
    desc=r"(?:,\s*"+J+r")?"
    patterns=[(op,re.compile(r"\s*(?:"+pat+r")")) for op,pat in (
        ("base",r"const (?:rule|\{ style, keyframes \}) = getKeyframesRule\(t?\);|const sheet = new CSSStyleSheet\(\);|sheet\.replaceSync\("+J+r"\);|const keyframes = sheet\.cssRules\[0\];|style\.remove\(\);"),
        ("capture",r"const "+captured+r" = "+obj+r"(?:\.cssRules)?"+position+r";"),
        ("mutation",obj+r"\.(appendRule|deleteRule)\(("+J+r")\);"),
        ("length",r"assert_equals\("+obj+r"(?:\.cssRules)?\.length,\s*"+val+desc+r"\);"),
        ("indexed",r"assert_equals\("+obj+r"(?:\.cssRules)?"+position+r"(?:"+attr+r")?,\s*"+val+desc+r"\);"),
        ("held",r"assert_equals\("+captured+attr+r",\s*"+val+desc+r"\);"),
    )]
    at=0
    rows=[]
    while code[at:].strip():
        for op,pat in patterns:
            m=pat.match(code,at)
            if m:break
        else: raise ValueError("unprojected frame roster action: "+repr(code[at:]))
        at=m.end()
        if op=="base": continue
        if op=="capture":
            name,index=m.groups()
            # The pinned members capture a live handle before any mutation.
            assert not roster
            captures[name]=int(index)
            continue
        if op=="mutation":
            verb,value=m.groups()
            roster.append(dict(action="append" if verb=="appendRule" else "remove",value=decode(value)))
            continue
        req=dict(op="frame_list",text=source,roster=list(roster))
        if op=="length":
            req["frame_query"]="length"
            rows.append(step(req,count=int(m[1])))
            continue
        ref,field,value=m.groups()
        if op=="held": req["hold"]=captures[ref]
        else: req["frame_index"]=int(ref)
        req["frame_query"]={None:"key_text","keyText":"key_text","parentRule":"parent_rule","parentStyleSheet":"parent_sheet"}[field]
        if value=="undefined": rows.append(step(req,indexed_missing=True))
        elif value in {"keyframes","style.sheet","null"}: rows.append(step(req,owner={"keyframes":17,"style.sheet":23,"null":None}[value]))
        else: rows.append(step(req,text=decode(value)))
    return rows

def expanded_decl_shorthand(body):
    names=re.search(r"shorthandProperties = \[(.*?)\];",body,re.S)
    assert names
    props=[decode(q) for q in re.findall(J,names[1])]
    calls=[]
    definitions=re.findall(r"""test\(function\(\)\s*\{\s*assert_true\(can(Set|Remove)Property\(propertyName(?:,\s*('.*?'))?\),\s*'[^']+'\);\s*\},\s*'shorthand ' \+ propertyName \+ ('[^']+')\);""",body)
    assert len(definitions)==4
    for prop in props:
        actions=[]
        for verb,priority,suffix in definitions:
            if verb=="Set":
                actions.append(dict(action="set",property=prop,value="initial",priority=decode(priority)))
                expected="initial"
            else:
                actions.append(dict(action="remove",property=prop))
                expected=""
            calls.append(dict(name="shorthand "+prop+decode(suffix),projected_assertions=[
                step(dict(op="declarations",decl_actions=list(actions),property=prop),text=expected)]))
    return calls

def expanded_decl_logical(body):
    props={}
    for kind,items in re.findall(r'const (PHYSICAL|LOGICAL)_PROPS = \[(.*?)\];',body,re.S):
        props[kind]=[decode(x) for x in re.findall(J,items)]
    p,l=props["PHYSICAL"],props["LOGICAL"]
    order=p+l
    assert len(set(order))==8
    name="<missing>"
    m=re.search(r'\},\s*('+J+r')\s*\+\s*('+J+r')\);',body)
    if m: name=decode(m[1])+decode(m[2])
    actions=[dict(action="text",value="; ".join(f"{prop}: {i}px" for i,prop in enumerate(order)))]
    rows=[]
    def equal_values():
        for i,prop in enumerate(order):
            rows.append(step(dict(op="declarations",decl_actions=list(actions),property=prop),text=f"{i}px"))
    def relative(after,before):
        for a in after:
            for b in before:
                rows.append(step(dict(op="declarations",decl_actions=list(actions),property=a,after_property=b),ordered_after=True))
    equal_values()
    relative(l,p)
    setters=re.findall(r'style\.setProperty\(('+J+r'),\s*('+J+r')\);',body)
    assert len(setters)==2
    action,value=(decode(x) for x in setters[0])
    actions.append(dict(action="set",property=action,value=value))
    equal_values()
    relative([action],l);relative(l,[x for x in p if x!=action])
    action,value=(decode(x) for x in setters[1])
    actions.append(dict(action="set",property=action,value=value))
    equal_values()
    relative(p,l)
    return [dict(name=name,projected_assertions=rows)]

def expanded_decl_setters(tests,body):
    subprops={decode(name):[decode(item) for item in re.findall(J,items)]
              for name,items in re.findall(r"("+J+r"): \[([^\]]*)\]",body)}
    call=r"(longhand|shorthand)\(("+J+r"),\s*("+J+r")(?:,\s*("+J+r"))?\)"
    def parse_sides(match):
        fn,n,v,p=match.groups()
        names=[decode(n)] if fn=="longhand" else subprops[decode(n)]
        return [dict(name=name,value=decode(v),priority=decode(p) if p else "") for name in names]
    output=[]
    for name,code in tests:
        init=re.search(r"let expectedDecls = \[(.*?)\];\s*let block = generateCSSDeclBlock\(expectedDecls\);",code,re.S)
        assert init
        expected=[d for m in re.finditer(call,init[1]) for d in parse_sides(m)]
        assert expected
        actions=[dict(action="text",value="; ".join(f'{d["name"]}: {d["value"]}'+(f' !{d["priority"]}' if d["priority"] else "") for d in expected))]
        rows=[]
        patterns=[(op,re.compile(r"\s*(?:"+pat+r")")) for op,pat in (
            ("check",r'checkDeclarationsAnyOrder\(block, expectedDecls, '+J+r'\);'),
            ("set",r'block\.setProperty\(('+J+r'),\s*('+J+r')(?:,\s*('+J+r'))?\);'),
            ("attr",r'block\.([A-Za-z]+) = ('+J+r');'),
            ("expected_record",r"expectedDecls\[(\d+)\] = "+call+r";"),
            ("expected_priority",r"expectedDecls\[(\d+)\]\.priority = ("+J+r");"),
            ("expected_push",r"expectedDecls\.push\("+call+r"\);"),
            ("expected_for",r"for \(let i = (\d+); i < (\d+); i\+\+\) \{\s*expectedDecls\[i\]\.(value|priority) = ("+J+r");\s*\}"),
        )]
        at=init.end()
        while code[at:].strip():
            for op,r in patterns:
                m=r.match(code,at)
                if m:break
            else:raise ValueError("unprojected declaration setter "+repr(code[at:]))
            at=m.end()
            if op=="check":
                base=dict(op="declarations",decl_actions=list(actions))
                rows.append(step(base,count=len(expected)))
                rows.extend(step(dict(base,property=d["name"]),text=d["value"],priority=d["priority"]) for d in expected)
            elif op=="set":
                n,v,p=m.groups()
                actions.append(dict(action="set",property=decode(n),value=decode(v),priority=decode(p) if p else ""))
            elif op=="attr":
                actions.append(dict(action="set",property=re.sub(r"[A-Z]",lambda q:"-"+q[0].lower(),m[1]),value=decode(m[2])))
            elif op=="expected_record":expected[int(m[1])]=parse_sides(re.search(call,m[0]))[0]
            elif op=="expected_priority":expected[int(m[1])]["priority"]=decode(m[2])
            elif op=="expected_push":expected.extend(parse_sides(re.search(call,m[0])))
            else:
                for k in range(int(m[1]),int(m[2])): expected[k][m[3]]=decode(m[4])
        output.append(dict(name=name,projected_assertions=rows))
    return output

def expanded_keyframe_style(tests,body,raw):
    source=re.search(r"<style[^>]*>(.*?)</style>",raw,re.S)[1]
    sheet_index=int(re.search(r"keyframesRule = styleSheet\.cssRules\[(\d+)\]",body)[1])
    frames={n:int(i) for n,i in re.findall(r"var (\w+Rule) = keyframesRule\.cssRules\[(\d+)\]",body)}
    out=[]
    actions=[]
    rules=r"(\w+Rule)"
    pats=[(k,re.compile(r"\s*(?:"+v+r")")) for k,v in (
        ("name",r"assert_equals\(keyframesRule\.name, ("+J+r")\);"),
        ("object",r"assert_equals\(typeof "+rules+r"\.style, (\"object\")\);"),
        ("value",r"assert_equals\("+rules+r"\.style\.(\w+), ("+J+r")(?:, "+J+r")?\);"),
        ("set",rules+r"\.style\.(\w+) = ("+J+r");"),
        ("text",rules+r"\.style = ("+J+r");"),
    )]
    def camel(s):return re.sub(r"[A-Z]",lambda q:"-"+q[0].lower(),s)
    for name,code in tests:
        rows=[]
        at=0
        while code[at:].strip():
            for op,pattern in pats:
                m=pattern.match(code,at)
                if m:break
            else:raise ValueError("unprojected keyframe style: "+repr(code[at:]))
            at=m.end()
            req=dict(op="frame_list",text=source,sheet_rule=sheet_index,roster=list(actions))
            if op=="name":rows.append(step(dict(req,frame_query="name"),text=decode(m[1])))
            elif op=="object":rows.append(step(dict(req,frame_query="style_len",frame_index=frames[m[1]]),text=decode(m[2])))
            elif op=="value":rows.append(step(dict(req,frame_query="style",frame_index=frames[m[1]],property=camel(m[2])),text=decode(m[3])))
            elif op=="set":actions.append(dict(action="style_set",index=frames[m[1]],property=camel(m[2]),value=decode(m[3])))
            else:actions.append(dict(action="style_text",index=frames[m[1]],value=decode(m[2])))
        out.append(dict(name=name,projected_assertions=rows))
    return out

def expanded_keyframe_roster(tests,raw):
    source=re.search(r"<style[^>]*>(.*?)</style>",raw,re.S)[1]
    output=[]
    for name,code in tests:
        rows=[]
        current={}
        finds={}
        embedded=None
        pats=[(k,re.compile(r"\s*(?:"+v+r")")) for k,v in (
            ("sheet",r"(?:var|const) (\w+) = document\.styleSheets\[0\]\.cssRules\[(\d+)\];"),
            ("runtime_style",r'const style = document\.createElement\("style"\);|document\.head\.appendChild\(style\);|const rules = style\.sheet\.cssRules;|style\.remove\(\);'),
            ("embedded",r"style\.textContent = `([^`]+)`;"),
            ("mutation",r"(\w+)\.(appendRule|deleteRule)\(("+J+r")\);"),
            ("rename",r"(\w+)\.name = ("+J+r");"),
            ("find",r"var (\w+) = (\w+)\.findRule\(("+J+r")\);"),
            ("getter",r"assert_equals\((\w+)(?:\.cssRules)?(?:\[(\d+)\])?(?:\.(name|length|cssText))?(\.replace\(/\\s/g, \"\"\))?,\s*("+J+r"|null|undefined|\d+),\s*"+J+r"\);"),
        )]
        at=0
        while code[at:].strip():
            for op,pat in pats:
                m=pat.match(code,at)
                if m:break
            else:raise ValueError("unprojected keyframe rule roster: "+repr(code[at:]))
            at=m.end()
            if op=="runtime_style": continue
            if op=="embedded":
                assert "${" not in m[1]
                embedded=m[1]
                continue
            if op=="sheet":current[m[1]]=[int(m[2]),[]];continue
            if op=="mutation":
                obj,verb,value=m.groups();current[obj][1].append(dict(action="append" if verb=="appendRule" else "remove",value=decode(value)));continue
            if op=="rename":current[m[1]][1].append(dict(action="rename",value=decode(m[2])));continue
            if op=="find":finds[m[1]]=(m[2],decode(m[3]));continue
            obj,index,member,minimize,expected=m.groups()
            src=source
            find=None
            if obj=="rules":
                assert embedded is not None and index is not None
                src=embedded
                sheet_index=int(index)
                index=None;actions=[]
            else:
                if obj in finds:obj,find=finds[obj]
                sheet_index,actions=current[obj]
            req=dict(op="frame_list",text=src,sheet_rule=sheet_index,roster=list(actions),
                     frame_query={"name":"name","length":"length","cssText":"css_text",None:"css_text"}[member])
            if find is not None:req["find_keys"]=find
            if index is not None:req["frame_index"]=int(index)
            if expected in {"undefined","null"}:proof=step(req,indexed_missing=True)
            elif member=="length":proof=step(req,count=int(expected))
            else:proof=step(req,text=decode(expected))
            if minimize:proof["remove_ascii_whitespace"]=True
            rows.append(proof)
        output.append(dict(name=name,projected_assertions=rows))
    return output

def expanded_css_text(tests,raw):
    stylesheet=re.search(r"<style>\s*(.*?)\s*</style>",raw,re.S)[1]
    output=[]
    actions=[dict(action="rule",value=stylesheet)]
    set_pattern=r'cssRule\.style\.cssText = ('+J+r'|`[^`]*`);'
    get_pattern=r'assert_equals\(cssRule\.style\.cssText, ('+J+r')\);'
    for name,code in tests:
        rows=[]
        at=0
        while code[at:].strip():
            setter=re.match(r"\s*"+set_pattern,code[at:])
            getter=re.match(r"\s*"+get_pattern,code[at:])
            assert bool(setter)!=bool(getter)
            if setter:
                js=setter[1]
                if js.startswith("`"):
                    assert "${" not in js and "\\" not in js
                    text=js[1:-1]
                else:text=decode(js)
                actions.append(dict(action="text",value=text))
                at+=setter.end()
            else:
                rows.append(step(dict(op="declarations",decl_actions=list(actions),serialization=True),css_text=decode(getter[1])))
                at+=getter.end()
        output.append(dict(name=name,projected_assertions=rows))
    return output

def expanded_cases(filename,tests,body,raw):
    if filename=="cssom-setProperty-shorthand.html": return expanded_decl_shorthand(body)
    if filename=="cssstyledeclaration-setter-logical.html": return expanded_decl_logical(body)
    if filename=="cssstyledeclaration-setter-declarations.html": return expanded_decl_setters(tests,body)
    if filename=="style-set-cssText.html": return expanded_css_text(tests,raw)
    if filename=="CSSKeyframeRule.html": return expanded_keyframe_style(tests,body,raw)
    if filename=="CSSKeyframesRule.html": return expanded_keyframe_roster(tests,raw)
    raise AssertionError(filename)

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for arg in ("standards","corpus-root","ledger","native","chromium","output"):
        ap.add_argument("--"+arg,type=Path,required=True)
    ap.add_argument("--retain",action="store_true")
    a=ap.parse_args()
    exact_path=a.standards/"goal-css47/cssom-exact.py"
    spec=importlib.util.spec_from_file_location("exact",exact_path)
    exact=importlib.util.module_from_spec(spec);spec.loader.exec_module(exact)
    exact.SOURCE=a.corpus_root/"wpt-css-corpus-v12"/("wpt-"+exact.REVISION)
    exact.TREE=a.corpus_root/"chromium-reference-local/wpt-official-v7/source"
    inv=a.corpus_root/"wide-conformance-v16/css-inventory-v15.json"
    pinned_inventory=hashlib.sha256(inv.read_bytes()).hexdigest()
    assert pinned_inventory=="46753f0c92ffbe58c0420f59cb117b947eb6016cf68b966364a7457b49616737"
    assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()==exact.CHROME
    old=json.loads(a.ledger.read_bytes())
    assert old["revision"]==exact.REVISION and old["denominator"]==40514 and len(set(old["verified_urls"]))==old["verified"]
    blobs=exact.git_blobs(exact.TREE)
    residents={f["path"]:f for f in json.loads(inv.read_bytes())["files"]}
    import sys
    sys.path.insert(0,str(exact.SOURCE/"tools"));import localpaths
    from manifest.sourcefile import SourceFile
    rows=[]
    for filename,pin in (FIXTURES if a.retain else EXPANDED).items():
        path="css/cssom/"+filename
        assert blobs[path]==("100644",pin) and residents[path]["type"]=="testharness"
        raw=exact.verified_bytes(exact.SOURCE/path,blobs[path])
        typ,variants=SourceFile(str(exact.SOURCE),path,"/",hash=pin,contents=raw).manifest_items()
        assert typ=="testharness" and [v.url for v in variants]==["/"+path]
        document=raw.decode()
        tests,body=groups(document, fallback=filename in EXPANDED)
        if filename in EXPANDED:
            calls=expanded_cases(filename,tests,body,document)
        else:
            calls=[]
            assert tests
            for name,code in tests:
                if filename in ROSTERS: proof=roster_steps(code,body,document)
                elif filename in DECL: proof=declaration_steps(code,document,filename)
                elif filename in MEDIA: proof=media_steps(code,body,document,filename)
                elif filename=="escape.html": proof=escape_steps(code)
                elif filename=="selectorSerialize.html": proof=selector_steps(code,body)
                elif filename=="CSSStyleRule-selectorText-setter.html": proof=selector_set_steps(code,document)
                else: proof=keyframe_steps(code,document,filename.endswith("edge-cases.html"))
                assert proof
                calls.append(dict(name=name,projected_assertions=proof))
        assert calls
        for group in calls:
            for check in group["projected_assertions"]:
                result=subprocess.run([str(a.native)],input=json.dumps(check["request"]).encode(),capture_output=True,timeout=5,check=True)
                assert not result.stderr
                value=json.loads(result.stdout)
                check["native"]=value
                observed=dict(value)
                if check.get("remove_ascii_whitespace"): observed["text"]=re.sub(r"\s","",observed["text"])
                check["pass"]=all(observed.get(k)==expected for k,expected in check["expected"].items())
                if not check["pass"]: print(filename,group["name"],check,flush=True)
        rows.append(dict(id="/"+path,path=path,blob=pin,sha256=hashlib.sha256(raw).hexdigest(),helpers=list(HELPERS),calls=calls))
    exact.HELPERS=HELPERS
    exact.expected_name=lambda c:c["name"]
    stock=exact.chromium_run(a.chromium,rows,[])
    wins=[]
    for row in rows:
        row["chromium"]=stock[row["id"]]
        row["native_complete"]=all(c["pass"] for group in row["calls"] for c in group["projected_assertions"])
        row["already_counted"]=row["id"] in old["verified_urls"]
        if row["chromium"]["status"]=="match" and row["native_complete"] and not row["already_counted"]:
            wins.append(row["id"])
    result=dict(revision=exact.REVISION,denominator=40514,inventory_sha256=pinned_inventory,
                chromium_sha256=exact.CHROME,native_sha256=hashlib.sha256(a.native.read_bytes()).hexdigest(),
                prior_sha256=hashlib.sha256(a.ledger.read_bytes()).hexdigest(),new_verified_ids=sorted(wins),results=rows)
    a.output.write_bytes(gzip.compress((json.dumps(result,sort_keys=True)+"\n").encode(),mtime=0))
    print(json.dumps(dict(total_originals=len(rows),native_complete=sum(r["native_complete"] for r in rows),new_verified_ids=wins,
        test_groups=sum(len(r["calls"]) for r in rows),projected_assertions=sum(len(c["projected_assertions"]) for r in rows for c in r["calls"])),sort_keys=True))

if __name__=="__main__": main()
