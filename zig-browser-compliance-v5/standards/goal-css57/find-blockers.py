#!/usr/bin/env python3
"""Group original reftest test-side refusals whose reference already renders."""
import argparse
from collections import Counter,defaultdict
import gzip,json
from hashlib import sha256
import importlib.util
from pathlib import Path
from html.parser import HTMLParser
import re

class CSS(HTMLParser):
    def __init__(self, raw):
        super().__init__(convert_charrefs=True)
        self.in_style=False
        self.fragments=[]
        self.feed(raw.decode())
        self.close()
    def handle_starttag(self, tag, attrs):
        self.in_style|=tag=="style"
        self.fragments += [v for k,v in attrs if k=="style" and v]
    def handle_endtag(self, tag):
        if tag=="style":self.in_style=False
    def handle_data(self,data):
        if self.in_style:self.fragments.append(data)
    def handle_comment(self,data):
        if self.in_style:self.fragments.append(data)
    def tags(self):
        raw=re.sub(r"/\*[\s\S]*?\*/","", ";".join(self.fragments))
        return sorted({name.lower() for name in re.findall(r"(?:^|[;{])\s*([-A-Za-z][-A-Za-z0-9]*)\s*:", raw)}
                    | {r.lower() for r in re.findall(r"@[A-Za-z][A-Za-z0-9-]+",raw)})

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for k in ("workspace","release","preflight","output"):
        ap.add_argument("--"+k,type=Path,required=True)
    a=ap.parse_args()
    p=Path(__file__).with_name("static-census.py")
    sp=importlib.util.spec_from_file_location("census",p)
    m=importlib.util.module_from_spec(sp);sp.loader.exec_module(m)
    x=m.load_helpers(a.workspace,a.release)
    pre=json.loads(gzip.decompress(a.preflight.read_bytes()))
    assert pre["revision"]==x.wpt.REVISION and pre["denominator"]==40514 and pre["inventory_sha256"]==x.m.helper.PIN
    catalogue=x.wpt.git_blobs(x.m.GIT)
    families=defaultdict(Counter)
    descriptive=defaultdict(Counter)
    groups=defaultdict(list)
    for r in pre["results"]:
        result=r["preflight"]
        if result["reference"]!="admitted" or not result["test"].startswith("unsupported:"):continue
        test_status=result["test"].removeprefix("unsupported:")
        raw=x.wpt.verified_bytes(x.m.SOURCE/r["test"],catalogue[r["test"]])
        assert x.m.sha(raw)==r["test_sha256"] and catalogue[r["test"]][1]==r["test_blob"]
        families[r["group"]][test_status]+=1
        props=CSS(raw).tags()
        descriptive[test_status].update(props)
        groups[(r["group"],test_status)].append({"url":r["url"],"features":props})
    out={"revision":pre["revision"],"denominator":pre["denominator"],"native_sha256":pre["native_sha256"],
         "preflight_sha256":sha256(a.preflight.read_bytes()).hexdigest(), "scope":len(pre["results"]),
         "warning":"Observed first native refusal only; CSS features are textual co-occurrences and do not imply causation or forecast wins.",
         "opportunities":[{"family":f,"reason":reason,"count":len(rows),"rows":rows}
                          for (f,reason),rows in sorted(groups.items(),key=lambda g:(-len(g[1]),g[0]))],
         "families":families,"observed_features":{k:v.most_common(40) for k,v in descriptive.items()}}
    raw=json.dumps(out,sort_keys=True,separators=(",",":")).encode()+b"\n"
    a.output.write_bytes(gzip.compress(raw,mtime=0) if a.output.suffix==".gz" else raw)
    for row in out["opportunities"][:25]:print(row["count"],row["family"],row["reason"])

if __name__=="__main__":
    main()
