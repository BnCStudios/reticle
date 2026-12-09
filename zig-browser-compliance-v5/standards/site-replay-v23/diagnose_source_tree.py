"""Classify first strict-tree mismatch without emitting archived page source."""
import argparse
import hashlib
import json
from pathlib import Path
import re

TOKEN=re.compile(rb"</?([a-zA-Z][a-zA-Z0-9:_-]*)")
VOID={b"area",b"base",b"br",b"col",b"embed",b"hr",b"img",b"input",b"link",b"meta",b"param",b"source",b"track",b"wbr"}
RAW={b"script",b"style",b"textarea",b"title"}
WS=b" \t\r\n\x0c"

def tag_end(body, index):
    quote=None
    for j in range(index,len(body)):
        c=body[j]
        if quote is not None:
            if c==quote: quote=None
        elif c in (34,39): quote=c
        elif c==62: return j
    raise ValueError("Unterminated tag")

def classify(body):
    stack=[]
    i=0
    for _ in range(len(body)):
        if i>=len(body): break
        i=body.find(b"<",i)
        if i<0: break
        if body[i:i+4]==b"<!--":
            i=body.index(b"-->",i+4)+3
            continue
        if body[i:i+9].lower()==b"<!doctype":
            i=tag_end(body,i+9)+1
            continue
        m=TOKEN.match(body,i)
        if not m:
            i+=1
            continue
        tag=m[1].lower()
        end=tag_end(body,m.end())
        rawattr=body[m.end():end].strip(WS)
        closing=body[i+1]==47
        i=end+1
        if closing:
            expected=stack[-1] if stack else None
            if rawattr or not expected or tag!=expected[0]:
                return {"closing":tag.decode(),"stack_top":None if expected is None else expected[0].decode(),
                        "stack_top_has_trailing_solidus":expected is not None and expected[1],
                        "in_svg_subtree":any(old==b"svg" for old,_ in stack),
                        "in_math_subtree":any(old==b"math" for old,_ in stack),
                        "byte_offset":m.start()}
            stack.pop()
        elif tag in RAW:
            q=re.compile(rb"</"+tag+rb"[ \t\r\n\x0c\x0b]*>",re.I).search(body,i)
            if not q: return None
            i=q.end()
        elif tag not in VOID:
            stack.append((tag,rawattr.endswith(b"/")))
    return None

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("verified_observations",type=Path)
    p.add_argument("raw_folder",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    observations=json.loads(a.verified_observations.read_bytes())
    result={}
    for row in observations["results"]:
        if row["desktop"].get("reason")!="UnsupportedEndTag": continue
        slug=re.sub("[^a-z0-9]+","-",row["name"].lower()).strip("-")
        blob=(a.raw_folder/(slug+".html")).read_bytes()
        if hashlib.sha256(blob).hexdigest()!=row["main_html_sha256"]: raise ValueError("Unexpected HTML bytes")
        result[row["name"]]=classify(blob)
    a.output.write_text(json.dumps(result,indent=2)+"\n")
    print(json.dumps(result))
