"""Compare exact, pinned upstream WPT tree fixtures with native Zig and Chromium."""
from __future__ import annotations
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

HERE=Path(__file__).resolve().parent
sys.path.insert(0,str(HERE.parent))
from chromium_gate import chromium_identity
from chrome_output import parse_pre

ROOT=HERE/"fixture/wpt-tree"
FILES={"adoption01.dat","blocks.dat","entities02.dat","tables01.dat","README.md","LICENSE.md"}
PIN="158.0.8127.107"
NS={"": "http://www.w3.org/1999/xhtml","svg":"http://www.w3.org/2000/svg",
    "math":"http://www.w3.org/1998/Math/MathML"}
ATTR_NS={"":None,"xlink":"http://www.w3.org/1999/xlink",
         "xml":"http://www.w3.org/XML/1998/namespace","xmlns":"http://www.w3.org/2000/xmlns/"}
SECTIONS={"description","data","errors","new-errors","document-fragment","script-on","script-off","document"}
DENY=re.compile(r"<\s*(?:script|iframe|frame|object|embed|img|picture|link|base|meta|audio|video|source|style|noscript)\b|(?:\b(?:src|srcset|href|action|formaction|poster|data|style|on[a-z]+)\s*=)|javascript\s*:|https?://",re.I)

class OutsideProjection(Exception):
    pass

def manifest_cases():
    locked=json.loads((HERE/"wpt_tree_manifest.json").read_bytes())
    rows=locked["files"]
    if {r["file"] for r in rows}!=FILES or len(rows)!=len(FILES):
        raise ValueError("Unexpected upstream fixture manifest membership.")
    texts={}
    for r in rows:
        data=(ROOT/r["file"]).read_bytes()
        if hashlib.sha256(data).hexdigest()!=r["sha256"] or len(data)>65536:
            raise ValueError("Upstream fixture integrity failed: "+r["file"])
        texts[r["file"]]=data.decode("utf-8")
    cases=[]
    for filename,data in sorted(texts.items()):
        if filename.endswith(".dat"):
            cases.extend(parse_cases(filename,data))
    if len({row["id"] for row in cases})!=len(cases) or not cases:
        raise ValueError("Fixture identities not unique.")
    return locked,cases

def parse_cases(filename,text):
    tests=[]; fields={}; active=None
    def store():
        if not fields: return
        if not {"data","errors","document"}<=fields.keys():
            raise ValueError(f"{filename}: missing required upstream section")
        source="\n".join(fields["data"])
        suffix=len(tests)+1
        test={"id":f"{filename}:{suffix:04d}","source":source,
              "sha256":hashlib.sha256(source.encode()).hexdigest()}
        if "document-fragment" in fields:
            test["skip"]="Fragment context not enrolled."
        elif "script-on" in fields or DENY.search(source):
            test["skip"]="Script-on or resource-capable markup excluded from this inert run."
        else:
            try:
                test["expected"]=expected_tree(fields["document"])
            except OutsideProjection as exc:
                test["skip"]=str(exc)
        tests.append(test)
    for line in text.split("\n"):
        if line.startswith("#") and line[1:] in SECTIONS:
            key=line[1:]
            if key=="description" or key=="data" and "data" in fields:
                store()
                fields={}
            if key in fields:
                raise ValueError(f"{filename}: duplicate section")
            fields[key]=[]
            active=key
        elif active is None:
            if line.strip():
                raise ValueError(f"{filename}: bytes outside test sections")
        else:
            fields[active].append(line)
    store()
    return tests

def attr_key(a):
    return (a["namespace"] or "",a["local_name"],a["value"])

def parse_qualified(value,lookup):
    if " " not in value:
        return lookup[""],value
    prefix, local=value.split(" ",1)
    if prefix not in lookup or not local or " " in local:
        raise OutsideProjection("Unknown namespace projection.")
    return lookup[prefix],local

def expected_tree(lines):
    rows=[]; stack={}; i=0
    while i<len(lines):
        line=lines[i]; i+=1
        if line=="":
            continue
        if not line.startswith("| "):
            raise ValueError("Invalid upstream DOM line.")
        body=line[2:]; indent=len(body)-len(body.lstrip(" "))
        if indent%2:
            raise ValueError("Malformed tree indentation.")
        depth=indent//2; node=body[indent:]
        if node=="content":
            raise OutsideProjection("Template contents not in this DOM projection.")
        if node.startswith(("<!","<?")):
            continue # comments, doctypes, processing instructions not observed
        if node.startswith('"'):
            while not node.endswith('"') or len(node)==1:
                if i==len(lines):
                    raise ValueError("Unterminated upstream text node.")
                node+="\n"+lines[i]
                i+=1
            kind,value,namespace="text",node[1:-1],None
        elif node.startswith("<") and node.endswith(">"):
            namespace,value=parse_qualified(node[1:-1],NS)
            kind="element"
        else:
            m=re.fullmatch(r'([^=]+)="(.*)"',node,re.DOTALL)
            if not m:
                raise OutsideProjection("Unsupported expected DOM serialization.")
            if depth<1 or depth-1 not in stack or rows[stack[depth-1]]["kind"]!="element":
                raise ValueError("Upstream attribute has no parent element.")
            ns,key=parse_qualified(m[1],ATTR_NS)
            rows[stack[depth-1]]["attributes"].append({"namespace":ns,"local_name":key,"value":m[2]})
            continue
        parent=stack.get(depth-1)
        if depth>0 and parent is None:
            raise ValueError("Upstream node has no expected parent.")
        if parent is not None and rows[parent]["kind"]!="element":
            raise ValueError("Upstream node parent is not an element.")
        stack={k:v for k,v in stack.items() if k<depth}
        stack[depth]=len(rows)
        rows.append({"kind":kind,"parent":parent,"value":value,"namespace":namespace,"attributes":[]})
    for r in rows:r["attributes"].sort(key=attr_key)
    return rows

def chromium_reference(exe, cases):
    data=json.dumps([[c["id"],c["source"]] for c in cases],ensure_ascii=True).replace("<","\\u003c")
    html='<!doctype html><meta charset=utf-8><body><pre id="result"></pre><script>const cases='+data+''';
const parser = new DOMParser();
const results=cases.map(([id,source])=>{
  const document=parser.parseFromString(source,"text/html");
  const rows=[];
  function walk(from,parent) {
    for(const node of from.childNodes) {
      if(node.nodeType===1) {
        const i=rows.length;
        rows.push({kind:"element",parent,value:node.localName,namespace:node.namespaceURI,attributes:
          [...node.attributes].map(a=>({namespace:a.namespaceURI,local_name:a.localName,value:a.value}))});
        walk(node,i);
      } else if(node.nodeType===3) {
        rows.push({kind:"text",parent,value:node.data,namespace:null,attributes:[]});
      }
    }
  }
  walk(document,null);
  return {id,rows};
});
window.document.getElementById("result").textContent=JSON.stringify(results);
</script>'''
    with TemporaryDirectory(prefix="wpt-html-tree-") as td:
        root=Path(td); page=root/"fixture.html"; page.write_text(html,encoding="utf-8")
        result=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
            "--no-first-run","--disable-sync",f"--user-data-dir={root/'profile'}",page.as_uri()],
            capture_output=True,encoding="utf-8",timeout=45,check=True)
    actual=json.loads(parse_pre(result.stdout,"result"))
    if [x["id"] for x in actual]!=[c["id"] for c in cases]:
        raise ValueError("Incomplete or reordered Chromium report.")
    return {x["id"]: normalize(x["rows"]) for x in actual}

def normalize(rows):
    if not isinstance(rows,list) or len(rows)>4096:
        raise ValueError("Unexpected observed tree extent.")
    result=[]
    for i,r in enumerate(rows):
        p=r["parent"]
        if p is not None and (type(p) is not int or not 0<=p<i or result[p]["kind"]!="element"):
            raise ValueError("Invalid observed parent index.")
        if r["kind"] not in ("element","text") or not isinstance(r["value"],str):
            raise ValueError("Invalid observed tree node.")
        result.append({**{k:r[k] for k in ("kind","parent","value","namespace")},
            "attributes":sorted([{k:a[k] for k in ("namespace","local_name","value")} for a in r["attributes"]],key=attr_key)})
    return result

def native_reference(zig, source):
    p=subprocess.run([str(zig),"snapshot-dom"],input=source.encode(),capture_output=True,check=True,timeout=5)
    emit=json.loads(p.stdout)
    if emit.get("schema")!=2:
        raise ValueError("Native projection schema changed.")
    return {"error":emit["parse_error"]} if "parse_error" in emit else normalize(emit["nodes"])

def difference(expect,real):
    if isinstance(real,dict):
        return real
    for i in range(max(len(expect),len(real))):
        a=expect[i] if i<len(expect) else None
        b=real[i] if i<len(real) else None
        if a!=b:
            return {"row":i,"expected":a,"actual":b}
    return None

def run(chromium,zig,output):
    manifest, rows=manifest_cases()
    exe,version,sha=chromium_identity(chromium,PIN)
    eligible=[c for c in rows if "skip" not in c]
    observed=chromium_reference(exe,eligible)
    results=[]
    for case in rows:
        result={k:case[k] for k in ("id","sha256")}
        if "skip" in case:
            results.append({**result,"status":"out_of_scope","reason":case["skip"]})
            continue
        expected=case["expected"]
        browser=observed[case["id"]]
        try:
            native=native_reference(zig,case["source"])
        except (OSError,KeyError,ValueError,TypeError,subprocess.SubprocessError) as exc:
            results.append({**result,"status":"not_run","reason":str(exc)[:160]})
            continue
        results.append({**result,"status":"compared",
            "chromium_matches_upstream":browser==expected,"zig_matches_upstream":native==expected,
            "zig_matches_chromium":native==browser,"chromium_to_upstream_first_diff":difference(expected,browser),
            "zig_to_upstream_first_diff":difference(expected,native),
            "zig_to_chromium_first_diff":difference(browser,native)})
    counts=Counter(r["status"] for r in results)
    result={"schema":1,"scope":"Inert document-mode element/text, parent, namespace and attribute projection, not official wptrunner or full tests",
            "projection_excludes":["comment nodes","doctype nodes","processing instructions","lexical errors","source spans","fragment modes","script-enabled modes"],
            "source_revision":manifest["revision"],"chromium":{"version":version,"launcher_sha256":sha},
            "counts":{"fixtures":len(rows),"compared":counts["compared"],"out_of_scope":counts["out_of_scope"],
                      "not_run":counts["not_run"], **{k:sum(r.get(k) is True for r in results) for k in
                      ("chromium_matches_upstream","zig_matches_upstream","zig_matches_chromium")}},
            "cases":results}
    output.write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print(json.dumps(result["counts"]))
    if counts["not_run"] or not counts["compared"]:
        return 2
    return int(result["counts"]["zig_matches_upstream"]!=counts["compared"] or result["counts"]["zig_matches_chromium"]!=counts["compared"])

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("chromium","zig","output"):p.add_argument("--"+name,type=Path,required=True)
    a=p.parse_args()
    return run(a.chromium,a.zig.resolve(),a.output)

if __name__=="__main__":
    sys.exit(main())
