"""Compare author-supplied HTML attributes and namespaces against Chromium."""
from __future__ import annotations
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from chrome_output import parse_pre
from chromium_gate import chromium_identity

BASE = "<!doctype html><html><head></head><body>{}</body></html>"
CASES = [
    ("bare boolean attributes", '<input disabled hidden><button disabled>ok</button>'),
    ("unquoted vs explicit empty", '<p data-a=x data-b="">a</p>'),
    ("HTML ASCII case", '<DiV TITLE="mixed" DATA-ID=Hyphen>case</DiV>'),
    ("duplicate HTML attribute first wins", '<p id=one ID=two data-a=3 data-A=4>x</p>'),
    ("quoted markup punctuation", '<p title="a<b && c>d">text</p>'),
    ("numeric and named references", '<p title="&amp; &#65; &#x96ea; &not;">x</p>'),
    ("legacy semicolonless boundary in attribute", '<p title="&amp=1 &amp!">x</p>'),
    ("quoted CRLF preprocessing", '<p title="one\r\ntwo\rthree">text</p>'),
    ("UTF-8 attribute value and offset", '<p data-title="café 雪 🌱">inline</p>'),
    ("attributes in source insertion order", '<p z=last a=first class=class title=title>p</p>'),
    ("form and input attributes", '<form id=f><input name=email type=email required autocomplete=off></form>'),
    ("font data attributes after implied nodes", '<main lang=en title="sample"><p hidden>Hello</p></main>'),
    ("SVG attribute case adjustment", '<svg viewbox="0 0 10 10" preserveaspectratio="none"><title>Icon</title></svg>'),
    ("SVG namespace adjusted names and local fragments", '<svg xmlns="http://www.w3.org/2000/svg"><use xlink:href="#p"/></svg>'),
    ("SVG unprefixed attribute namespaces", '<svg><path id=p fill=none data-name=plain d="M0 0 L1 1"></path></svg>'),
    ("HTML attribute XML-like names remain ordinary", '<p xml:lang=en foo:bar=baz>text</p>'),
    ("SVG case-adjusted gradient attribute", '<svg><linearGradient gradientunits=userSpaceOnUse></linearGradient></svg>'),
    ("HTML within foreignObject integration point", '<svg><foreignObject><div data-test=a>one</div></foreignObject></svg>'),
    ("MathML element namespace and definitionURL", '<math><mi definitionurl="#x">A</mi></math>'),
    ("a small attribute corpus through implied end tags", '<ul><li data-id=a>a<li DATA-ID=b>b</ul>'),
]
PIN="158.0.8127.107"

def inventory():
    return [(f"HTML-A{i:03}",feature,BASE.format(fragment)) for i,(feature,fragment) in enumerate(CASES,1)]

def reference(exe):
    data=json.dumps([(key,src) for key,_,src in inventory()],ensure_ascii=True).replace("<","\\u003c")
    html='<!doctype html><meta charset=utf-8><body><pre id="result"></pre><script>const cases='+data+''';
const parser = new DOMParser();
const result = cases.map(([id,src]) => {
  const doc=parser.parseFromString(src,'text/html');
  const rows=[];
  function project(p,parent) {
    for(const el of p.childNodes) {
      if(el.nodeType===1){
        const i=rows.length;
        rows.push({kind:'element',parent,value:el.localName,namespace:el.namespaceURI,attributes:
          [...el.attributes].map(a=>({name:a.name,local_name:a.localName,namespace:a.namespaceURI,value:a.value}))});
        project(el,i);
      } else if(el.nodeType===3) {
        rows.push({kind:'text',parent,value:el.data,namespace:null,attributes:[]});
      }
    }
  }
  project(doc,null); return {id,rows};
});
document.getElementById('result').textContent=JSON.stringify(result);
</script>'''
    with TemporaryDirectory(prefix="zig-html-attrs-") as td:
        root=Path(td); p=root/"attribute-corpus.html"
        p.write_text(html,encoding="utf-8")
        out=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
                            "--no-first-run","--disable-sync",f"--user-data-dir={root/'profile'}",p.as_uri()],
                           stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=35,check=True,encoding="utf-8")
    rows=json.loads(parse_pre(out.stdout,"result"))
    if [x["id"] for x in rows]!=[i[0] for i in inventory()]:
        raise ValueError("Chromium returned missing, extra, or reordered attribute fixtures.")
    return {r["id"]: r["rows"] for r in rows}

def span(row,raw,required=False):
    if row is None:
        if required: raise ValueError("Authored token is missing its source bounds.")
        return None
    if set(row)!={"start","end"} or type(row["start"]) is not int or type(row["end"]) is not int:
        raise ValueError("Source span is not a half-open byte range.")
    start,end=row["start"],row["end"]
    if not 0<=start<=end<=len(raw):
        raise ValueError("Source span points outside encoded source.")
    return raw[start:end].decode("utf-8") # checks UTF-8 boundary, not character index

def project_native(result,source):
    raw=source.encode("utf-8")
    if result.get("schema")!=2 or not isinstance(result.get("nodes"),list):
        raise ValueError(f"Native HTML DOM projection unavailable: {result!r}")
    nodes=[]
    spans={"authored_elements":0,"synthetic_elements":0,"attribute_spans":0}
    for i,row in enumerate(result["nodes"]):
        is_element=row["kind"]=="element"
        parent=row["parent"]
        if parent is not None and (type(parent) is not int or parent<0 or parent>=i or nodes[parent]["kind"]!="element"):
            raise ValueError("Invalid preorder parent.")
        if row["kind"] not in ("element","text"):
            raise ValueError("Unexpected projection kind.")
        if row["origin"] not in ("authored","implied","reconstructed","text"):
            raise ValueError("Unexpected node provenance.")
        tag=span(row["start_tag"],raw,required=is_element and row["origin"]=="authored")
        if is_element:
            if row["origin"]=="authored":
                if not tag or not tag.startswith("<") or not tag.endswith(">"):
                    raise ValueError("Authored span is not the original start tag.")
                spans["authored_elements"]+=1
            else:
                spans["synthetic_elements"]+=1
        attrs=[]
        for a in row["attributes"]:
            name=span(a["name_span"],raw,required=True)
            if not name or name.lower()!=a["name"].lower():
                raise ValueError("Attribute span and normalized key disagree.")
            span(a["value_span"],raw)
            spans["attribute_spans"]+=1
            attrs.append({k:a[k] for k in ("name","local_name","namespace","value")})
        if not is_element and (attrs or row["namespace"] is not None):
            raise ValueError("Native text node has element metadata.")
        nodes.append({**{k:row[k] for k in ("kind","parent","value","namespace")},"attributes":attrs})
    return nodes,spans

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--zig",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    exe,version,digest=chromium_identity(a.chromium,PIN)
    expected=reference(exe)
    cases=[]
    for key,feature,source in inventory():
        row={"id":key,"feature":feature,"fixture_sha256":hashlib.sha256(source.encode()).hexdigest(),
             "chromium":expected[key]}
        try:
            p=subprocess.run([str(a.zig.resolve()),"snapshot-dom"],input=source.encode(),
                             capture_output=True,timeout=4,check=True)
            nodes,spans=project_native(json.loads(p.stdout),source)
            row.update(status="pass" if nodes==expected[key] else "fail",zig=nodes,source_span_checks=spans)
        except (OSError,subprocess.SubprocessError,KeyError,TypeError,ValueError) as exc:
            row.update(status="not_run",reason=str(exc)[:300])
        cases.append(row)
    c=Counter(r["status"] for r in cases)
    result={"schema":1,"scope":"HTML DOM tree/ordered attributes and namespaces; separate byte source span validators",
            "browser":{"version":version,"launcher_sha256":digest},
            "counts":{k:c[k] for k in ("pass","fail","not_run")},"cases":cases}
    a.output.write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print(result["counts"])
    return 2 if c["not_run"] else 1 if c["fail"] else 0

if __name__=="__main__":
    sys.exit(main())
