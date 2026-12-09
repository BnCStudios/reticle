"""Inventory stylesheet links in verified archived HTML, without requesting them."""
import argparse
from html.parser import HTMLParser
import hashlib
import json
from pathlib import Path
from urllib.parse import urljoin, urlsplit

class StaticLinks(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.rows=[]
        self.base=None
    def handle_starttag(self,tag,attrs):
        props={}
        for k,v in attrs:
            props.setdefault(k,v)
        if tag=="base" and self.base is None and props.get("href"):
            self.base=props["href"]
        if tag=="link" and "stylesheet" in (props.get("rel") or "").lower().split() and props.get("href"):
            self.rows.append((props["href"],"disabled" in props,props.get("media")))
    handle_startendtag=handle_starttag

def origin(u):
    q=urlsplit(u)
    return (q.scheme,q.hostname,q.port or {"https":443,"http":80}.get(q.scheme))

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("observations",type=Path)
    p.add_argument("raw_folder",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    cases=json.loads(a.observations.read_bytes())["results"]
    out=[]
    for row in cases:
        slug="".join(c if c.isalnum() else " " for c in row["name"].lower()).split()
        content=(a.raw_folder/("-".join(slug)+".html")).read_bytes()
        if hashlib.sha256(content).hexdigest()!=row["main_html_sha256"]: raise ValueError("Archive hash mismatched")
        parser=StaticLinks()
        parser.feed(content.decode("utf-8"))
        document_url=row["final_url"]
        base=urljoin(document_url,parser.base or document_url)
        refs=[(urljoin(base,ref),disable,media) for ref,disable,media in parser.rows]
        urls={u for u,disabled,media in refs if not disabled}
        out.append({"name":row["name"],"original_body_sha256":row["main_html_sha256"],
                    "link_tags":len(refs),"unique_non_disabled":len(urls),
                    "same_origin":sum(origin(u)==origin(document_url) for u in urls),
                    "cross_origin":sum(origin(u)!=origin(document_url) for u in urls),
                    "with_query":sum(bool(urlsplit(u).query) for u in urls),
                    "with_media":sum(bool(media) for _,disabled,media in refs if not disabled)})
    a.output.write_text(json.dumps({"scope":"Static top-level link attributes only; not a resource replay, CSS import graph, or observed fetches.","rows":out},indent=2)+"\n")
    for r in out: print(r["name"],r["same_origin"],r["cross_origin"],r["with_query"])

if __name__=="__main__":
    main()
