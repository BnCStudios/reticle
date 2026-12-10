import collections, importlib.util, json, sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urljoin, urlsplit

root = Path(sys.argv[1]).resolve()
s=importlib.util.spec_from_file_location("site_replay",root/"site-comparison-v23/replay.py")
r=importlib.util.module_from_spec(s); s.loader.exec_module(r)
_, inputs=r.load_original(root/"site-comparison-v17")

class Links(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.links=[]
        self.base=None
        self.noscript=0
        self.template=0
    def handle_startendtag(self,tag,attrs):
        self.handle_starttag(tag,attrs)
        self.handle_endtag(tag)
    def handle_endtag(self,tag):
        if tag=="noscript": self.noscript=max(0,self.noscript-1)
        if tag=="template": self.template=max(0,self.template-1)
    def handle_starttag(self,tag,attrs):
        if tag=="noscript": self.noscript+=1
        if tag=="template": self.template+=1
        d={}
        for k,v in attrs:d.setdefault(k,v or "")
        if tag=="base" and self.base is None and "href" in d and not self.noscript and not self.template:
            self.base=d["href"]
        if tag=="link" and "stylesheet" in d.get("rel","").lower().split():
            self.links.append((d,(self.noscript!=0),(self.template!=0)))

def origin(url):
    z=urlsplit(url)
    return (z.scheme,z.netloc)
rows=[]
for row,body in inputs:
    base=row["final_url"]
    p=Links();p.feed(body.decode("utf-8",errors="replace"));p.close()
    resolved_base=urljoin(base,p.base) if p.base is not None else base
    links=[];without_href=0
    for entry,n,t in p.links:
        if not entry.get("href"):
            without_href+=1;continue
        link=urljoin(resolved_base,entry["href"])
        links.append({"url":link,"same_origin":origin(base)==origin(link),"query":bool(urlsplit(link).query),
                      "media":entry.get("media",""),"crossorigin":entry.get("crossorigin"),
                      "integrity":bool(entry.get("integrity")),"noscript":n,"template":t})
    direct=[l for l in links if not(l["noscript"] or l["template"])]
    origins=collections.Counter(urlsplit(l["url"]).netloc for l in direct)
    rows.append({"url":row["url"],"final_url":base,"main_html_sha256":row["main_html_sha256"],
        "direct_stylesheet_occurrences":len(direct),"unique_direct_stylesheets":len({l["url"] for l in direct}),
        "same_origin_direct_stylesheet_occurrences":sum(l["same_origin"] for l in direct),
        "cross_origin_direct_stylesheet_occurrences":sum(not l["same_origin"] for l in direct),
        "query_bearing_direct_stylesheets":sum(l["query"] for l in direct),
        "noscript_or_template_stylesheets":len(links)-len(direct),"stylesheet_tags_without_href":without_href,
        "origins":dict(origins),"links":links})
assert len(rows)==10 and all(x["direct_stylesheet_occurrences"] for x in rows)
print(json.dumps({"input_proof":r.MANIFEST_SHA,"profile":"standard library HTMLParser lexical roster; not Chromium DOM, not an HTTP request log, no fetch", "rows":rows}, indent=2))
