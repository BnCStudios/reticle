#!/usr/bin/env python3
"""From source-attested isolated WPT proofs, build a unique exact replay plan."""
import argparse
from collections import defaultdict
import gzip
from hashlib import sha256
import json
from pathlib import Path
import re

PROFILE={
    "regular":["--font-plain-regular-only"],
    "plain-bold":["--font-plain"],
    "none":[],
    "plain-and-ahem-bold":["--font-plain","--font-ahem-bold"],
    "ahem-role-bold":["--font-plain","--font-ahem-bold","--strict-ahem-role"],
}
F=("test","reference","operator","test_sha256","reference_sha256","test_blob","reference_blob",
   "test_mime","reference_mime","test_ahem","reference_ahem")

def decode(path):
    raw=path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix==".gz" else raw),sha256(raw).hexdigest()

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for opt in ("catalog","prior","output"):ap.add_argument("--"+opt,type=Path,required=True)
    ap.add_argument("--lane",action="append",required=True,nargs=3,metavar=("NAME","PROFILE","ISOLATED_PROOF"))
    a=ap.parse_args()
    cat,c=decode(a.catalog); old,pin=decode(a.prior)
    assert c=="5dc253a7c5ede63ef7a5ba78dd38d1382632dfba7209f76cd2b101d4068a71da"
    assert cat["revision"]==old["revision"] and cat["denominator"]==old["denominator"]==40514
    previous=set(old["verified_urls"])
    assert len(previous)==old["verified"]==2052
    by_id={r["url"]:r for r in cat["results"]}
    grouped=defaultdict(set)
    source_lanes={}
    origins=defaultdict(list)
    seen=set()
    for lane,prof,source in a.lane:
        assert re.fullmatch("[a-z][a-z0-9-]{0,40}",lane) and lane not in source_lanes and prof in PROFILE
        file=Path(source)
        report,digest=decode(file)
        assert report.get("revision",report.get("wpt_revision"))==cat["revision"] and report["chromium_sha256"]==old["chromium_sha256"]
        q=report.get("official",report)
        ids=set(q["new_verified_ids"])
        rows={r["url"]:r for r in q["results"] if r["url"] in ids}
        assert set(rows)==ids and len(ids)==len(q["new_verified_ids"])
        for id in ids:
            r=rows[id]
            assert all(by_id[id][k]==r[k] for k in F)
            assert r["native"]["status"]==r["chromium"]["status"]=="pass"
            if id in previous:continue
            origins[id].append(lane)
            if id not in seen:grouped[prof].add(id);seen.add(id)
        source_lanes[lane]={"profile":prof,"role":"selection only; rerun on immutable candidate","file":file.name,
            "proof_sha256":digest,"isolated_candidates":len(ids),"already_credited":len(ids & previous)}
    assert sum(len(ids) for ids in grouped.values())==len(origins)
    out={"score":False,"denominator":40514,"revision":old["revision"],"chromium_sha256":old["chromium_sha256"],
        "catalog_sha256":c,"prior_ledger_sha256":pin,"lanes":source_lanes,"profile_groups":{p:{"flags":PROFILE[p],"ids":sorted(ids)}
        for p,ids in sorted(grouped.items())},"origins_by_id":origins,"unique_candidate_rows":len(origins)}
    a.output.write_text(json.dumps(out,sort_keys=True,indent=2)+"\n")
    print({p:len(ids) for p,ids in grouped.items()})
if __name__=="__main__":main()
