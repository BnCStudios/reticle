#!/usr/bin/env python3
"""Build a deduplicated candidate replay roster, not a release score."""
import argparse
from collections import defaultdict
import gzip
from hashlib import sha256
import json
from pathlib import Path
import re

WPT="87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
CAT="5dc253a7c5ede63ef7a5ba78dd38d1382632dfba7209f76cd2b101d4068a71da"
DEN=40514
FEATURES=[
    ("first-letter","first-letter/guarded-unicode-final.json.gz","regular",98),
    ("visible-overflow","visible-block-overflow/pinned-flow-final.json.gz","plain-bold",13),
    ("flow-root","flow-root/pinned-originals.json.gz","plain-bold",3),
    ("alpha","color/alpha-wpt-guarded.json.gz","none",12),
    ("border","borders/smoke-with-bold.json.gz","plain-and-ahem-bold",10),
    ("ahem-discovery","census/ahem-bold-v57b-compact.json.gz","ahem-role-bold",1),
]
FLAGS={
    "regular":["--font-plain-regular-only"],
    "plain-bold":["--font-plain"],
    "none":[],
    "plain-and-ahem-bold":["--font-plain","--font-ahem-bold"],
    "ahem-role-bold":["--font-plain","--font-ahem-bold","--strict-ahem-role"],
}
BASE=Path(__file__).resolve().parent.parent

def read(path):
    raw=path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix==".gz" else raw),sha256(raw).hexdigest()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for s in ("catalog","v57-ledger","output"):
        p.add_argument("--"+s,type=Path,required=True)
    a=p.parse_args()
    cat,cd=read(a.catalog);prev,pin=read(a.v57_ledger)
    assert cd==CAT and cat["revision"]==WPT and cat["denominator"]==DEN
    assert prev["revision"]==WPT and prev["chromium_sha256"]==CHROME and prev["denominator"]==DEN
    previous=set(prev["verified_urls"])
    assert len(previous)==prev["verified"]==1910
    official={r["url"]:r for r in cat["results"]}
    fields=("operator","test","reference","test_blob","reference_blob","test_sha256","reference_sha256","test_mime","reference_mime","test_ahem","reference_ahem")
    entries={}
    evidence={}
    author={}
    for lane,path,profile,n in FEATURES:
        q,d=read(BASE/path)
        assert q.get("revision",q.get("wpt_revision"))==WPT and q["chromium_sha256"]==CHROME
        assert q.get("denominator",DEN)==DEN
        if lane=="first-letter":
            ids={r["url"] for r in q["results"] if r["category"]=="both_match"}
            assert len(q["results"])==339
            assert all(re.fullmatch(r"/css/CSS2/selectors/first-letter-punctuation-\d+\.xht",i) for i in ids)
        else:ids=set(q["new_verified_ids"])
        assert len(ids)==n
        hits={r["url"]:r for r in q["results"] if r["url"] in ids}
        assert set(hits)==ids
        kept=0;old=0
        for id,r in hits.items():
            assert r["native"]["status"]==r["chromium"]["status"]=="pass"
            canon=official[id]
            assert all(canon[k]==r[k] for k in fields)
            if id in previous:
                old+=1
                continue
            if id not in entries:
                entries[id]={"profile":profile,"origins":[lane]}
                kept+=1
            else:
                entries[id]["origins"].append(lane)
            author.setdefault(id,[]).append(profile)
        evidence[lane]={"path":path,"sha256":d,"archived_matches":n,"net_unique_added_to_roster":kept,"already_v57":old}
    # The float patch has an independent exact original pair embedded among authored
    # geometry controls. Only the single pair is enrolled, never the controls.
    q,d=read(BASE/"floats/float-proof.json")
    assert q["pinned_wpt"]==WPT and q["chromium_sha256"]==CHROME and q["original_equality_case"]=={"zig":True,"chromium":True}
    id="/css/css-multicol/multicol-fill-auto-001.xht"
    canon=official[id]
    for side in ("test","reference"):
        a1=q["originals"][canon[side]]
        assert a1["git_blob"]==canon[side+"_blob"] and a1["source_sha256"]==canon[side+"_sha256"]
    evidence["floats"]={"path":"floats/float-proof.json","sha256":d,"archived_matches":1,"net_unique_added_to_roster":int(id not in previous and id not in entries),"already_v57":int(id in previous)}
    if id not in previous:
        if id not in entries:entries[id]={"profile":"ahem-role-bold","origins":["floats"]}
        else:entries[id]["origins"].append("floats")
    groups=defaultdict(list)
    for id,obj in sorted(entries.items()):
        groups[obj["profile"]].append(id)
    out={"score":False,"purpose":"verified source attestations for future exact candidate replay only",
         "denominator":DEN,"revision":WPT,"chromium_sha256":CHROME,"catalog_sha256":cd,"v57_ledger_sha256":pin,
         "unique_candidate_rows":len(entries),
         "profile_groups":{k:{"flags":FLAGS[k],"ids":ids} for k,ids in sorted(groups.items())},"lanes":evidence,
         "origins_by_id":{k:v["origins"] for k,v in sorted(entries.items())},"multi_lane_ids":sorted(k for k,v in entries.items() if len(v["origins"])>1)}
    a.output.write_text(json.dumps(out,sort_keys=True,indent=2)+"\n")
    for p,ids in groups.items():
        a.output.with_name("v58-"+p+"-ids.txt").write_text("\n".join(ids)+"\n")
    print("Unique uncredited original replay candidates:",len(entries),{k:len(v) for k,v in groups.items()})
    print({k:(v["archived_matches"],v["net_unique_added_to_roster"],v["already_v57"]) for k,v in evidence.items()})
if __name__=="__main__":main()
