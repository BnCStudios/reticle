"""Closed CSS2 rectangle-only stock source checks; not a general Ahem exception."""
from hashlib import sha256
from html.parser import HTMLParser
import re

METHOD="stock-css2-float-rectangles-no-font-demand-v59"
URLS={f"/css/CSS2/floats/float-avoids-float-with-margin-{i:03}.html" for i in range(1,9)}

class Shapes(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.body=self.style=self.seen=False
        self.depth=self.shapes=self.links=0
        self.entries=[]
    def handle_starttag(self,tag,attrs):
        d=dict(attrs)
        assert len(d)==len(attrs)
        if tag=="body":
            assert not self.seen and not attrs and not self.style
            self.body=self.seen=True
        elif self.body:
            assert tag=="div" and set(d)<={"class","id","style"}
            if "style" in d:self.entries.append(d["style"])
            self.depth+=1;self.shapes+=1
        elif tag=="style":
            assert not self.style
            self.style=True
        elif tag=="link" and d.get("rel")=="stylesheet":
            assert d.get("href")=="/fonts/ahem.css"
            self.links+=1
        else:assert tag in {"meta","link","html","head","title"}
    def handle_endtag(self,tag):
        if tag=="body":
            assert self.body and self.depth==0 and not self.style
            self.body=False
        elif self.body:
            assert tag=="div" and self.depth>0
            self.depth-=1
        elif tag=="style":self.style=False
        else:assert tag in {"head","html","title"}
    def handle_data(self,value):
        if self.body:assert not value.strip()
        if self.style:self.entries.append(value)
    def handle_startendtag(self,tag,attrs):
        assert tag in {"meta","link"}
        self.handle_starttag(tag,attrs)
    def handle_pi(self,data):raise ValueError("processing instruction outside closed rectangle proof")

def source_check(raw):
    p=Shapes()
    p.feed(raw.decode("utf-8","strict"));p.close()
    assert p.seen and not p.body and not p.style and p.depth==0 and p.links==1 and p.shapes>=3
    sheet=re.sub(r"/\*.*?\*/","","\n".join(p.entries),flags=re.S)
    assert not re.search(r"\\|@|(?i:\b(?:content\s*:|var\(|attr\(|env\(|url\()|(?:\d|\.)\s*(?:cap|ch|em|ex|ic|lh|rcap|rch|rem|rex|ric|rlh)\b)",sheet)
    font_decls=re.findall(r"(?i)\bfont\s*:([^;}]*)",sheet)
    assert all(x.strip()=="20px/1 Ahem" for x in font_decls)
    return {"body_shapes":p.shapes,"source_no_text_or_font_relative_geometry":True,
            "source_has_only_pinned_ahem_stylesheet":True,
            "sha256":sha256(raw).hexdigest()}

def common_row(r):
    assert r["url"] in URLS and r["operator"]=="==" and not r["metadata"]
    assert r["test_ahem"] and r["reference_ahem"]
    assert r["test_mime"]==r["reference_mime"]=="text/html"
    n,c=r["native"],r["chromium"]
    assert n["status"]==c["status"]=="pass" and n["different_pixels"]==c["different_pixels"]==0
    assert c["font_requested"] is False and c["font_requested_by_side"]=={"test":False,"reference":False}
    assert c["ahem_stylesheet_requested_by_side"]=={"test":True,"reference":True}
    assert n["pinned_ahem_outline_by_side"]=={"test":False,"reference":False}
    hashes={q[k+"_rgb_sha256"] for q in (n,c) for k in ("test","reference")}
    assert len(hashes)==1
    return hashes.pop()
