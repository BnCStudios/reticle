#!/usr/bin/env python3
"""Profile and folder blocker counts; property names are co-occurrences, not causes."""
from __future__ import annotations
import argparse,collections,gzip,importlib.util,json,re
from html.parser import HTMLParser
from pathlib import Path
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("all_static",HERE/"all-static.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
a=argparse.ArgumentParser(description=__doc__);a.add_argument("--preflight",type=Path,required=True);a.add_argument("--output",type=Path,required=True);args=a.parse_args()
rows,verified,sources=m.seal_inputs()
pre=json.loads(gzip.decompress(args.preflight.read_bytes()))
assert pre["native_sha256"]==m.BASE_PIN and pre["inventory_sha256"]==m.helper.PIN and pre["sealed_pairs"]==len(rows)
docs=pre["document_outcomes"];assert set(docs)==set(sources)
class CSS(HTMLParser):
    def __init__(self,raw):
        super().__init__(convert_charrefs=True);self.inside=False;self.decls=[];self.feed(raw.decode());self.close()
    def handle_starttag(self,tag,attrs):
        if tag=="style":self.inside=True
        for k,v in attrs:
            if k=="style" and v:self.decls.append(v)
    def handle_endtag(self,tag):
        if tag=="style":self.inside=False
    def handle_data(self,data):
        if self.inside:self.decls.append(data)
    def feature_set(self):
        data=re.sub(r"/\*.*?\*/","","{".join(self.decls),flags=re.S)
        props={k.lower() for k in re.findall(r"(?im)(?:^|[;{])\s*([-a-z][-\w]*)\s*:",data)}
        return props
properties={path:CSS(raw).feature_set() for path,raw in sources.items()}
grouping={}
for mode in m.PROFILE:
    top=collections.Counter();folder=collections.Counter();by_reason=collections.Counter();props_by_reason=collections.defaultdict(collections.Counter)
    test_pass_ref_fail=collections.Counter();ref_pass_test_fail=collections.Counter()
    for r in rows:
        if r["url"] in verified:continue
        test=docs[r["test"]][mode];ref=docs[r["reference"]][mode]
        if test==ref=="admitted":continue
        f="/".join(r["test"].split("/")[:3])
        if test=="admitted":test_pass_ref_fail[f]+=1
        if ref=="admitted":ref_pass_test_fail[f]+=1
        top[r["test"].split("/")[1]]+=1
        folder[f]+=1;by_reason.update(x for x in (test,ref) if x!="admitted")
        for source,status in ((r["test"],test),(r["reference"],ref)):
            if status=="admitted":continue
            props_by_reason[status].update(properties[source])
    grouping[mode]={"top_families_by_blocked_pairs":top.most_common(25),"top_subfamilies_by_blocked_pairs":folder.most_common(35),
        "blocked_document_endpoints_by_reason":by_reason.most_common(40),
        "top_css_property_cooccurrences_by_frequent_reason":{reason:props_by_reason[reason].most_common(18) for reason,_ in by_reason.most_common(10)},
        "test_admitted_reference_refused_by_subfamily":test_pass_ref_fail.most_common(15),
        "reference_admitted_test_refused_by_subfamily":ref_pass_test_fail.most_common(15)}
m.wpt.write_json(args.output,{"revision":m.wpt.REVISION,"denominator":40514,"uncredited_pairs":len(rows)-pre["prior_verified_overlap"],
        "candidate_sha256":m.BASE_PIN,"preflight_gzip_sha256":m.digest(args.preflight),
        "warning":"A tagged blocker is an observed script-free snapshot refusal; declaration frequencies in refused documents do not identify the failing property.",
        "profiles":grouping})
print({k:{"families":v["top_families_by_blocked_pairs"][:6],"reasons":v["blocked_document_endpoints_by_reason"][:8]} for k,v in grouping.items()})
