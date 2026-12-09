#!/usr/bin/env python3
"""Bind all v61 retention rows to exact candidate evidence; no new scores."""
import argparse
import gzip
from hashlib import sha256
import json
from pathlib import Path

def read(p):
    raw=p.read_bytes()
    return json.loads(gzip.decompress(raw) if p.suffix==".gz" else raw)

def pin(p):return sha256(p.read_bytes()).hexdigest()

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for name in ("ledger","render","cssom","physical","renderer","specified","computed","color","physical-probe","output"):
        ap.add_argument("--"+name,type=Path,required=True)
    a=ap.parse_args()
    ledger,render,cssom,physical=(read(p) for p in (a.ledger,a.render,a.cssom,a.physical))
    ref,revision=ledger["chromium_sha256"],ledger["revision"]
    assert ledger["verified"]==2375 and ledger["denominator"]==40514
    assert pin(a.ledger)=="3b10d085479654e3ee12341339bf32c72abf80f907691b7f1448e09f4cee0f5b"
    assert render["base_ledger_sha256"]==pin(a.ledger) and render["native_sha256"]==pin(a.renderer)
    for doc in (render,cssom,physical):
        assert doc["revision"]==revision
        assert doc.get("denominator",doc.get("population"))==40514
        assert doc.get("chromium_sha256",doc.get("chromium_reference_sha256"))==ref
    assert not render.get("diagnostic_only") and render.get("score") is not False
    retained={r["url"] for r in render["results"] if r["retained"] and any(x["native"]["status"]=="pass" for x in r["attempts"])}
    assert len(retained)==len(render["results"])==1599==render["retained"] and not render["lost_ids"]
    counts={"render":len(retained)}
    for k,n in (("specified",561),("computed",187),("color",27)):
        q=cssom[k]
        assert q["native_sha256"]==pin(getattr(a,k))
        ids={row["id"] for row in q["results"] if row["passed"]}
        assert not retained&ids and not q["lost"] and len(ids)==len(q["results"])==n==q["retained"]
        counts[k]=n; retained|=ids
    assert physical["candidate_sha256"]==pin(a.physical_probe)
    c,n=physical["chromium"],physical["new_native"]
    assert c["status"]=="match" and c["complete_names"] and c["all_requests_expected"] and c["harness_status"]==0
    assert n["status"]=="pass" and n["complete"] and {v["name"] for v in c["tests"] if v["status"]==0}==n["observations"].keys() and len(n["observations"])==7
    id="/css/css-values/absolute-length-units-001.html"
    assert physical["verified_ids"]==[id] and id not in retained
    retained.add(id); counts["physical"]=1
    assert retained==set(ledger["verified_urls"])
    a.output.write_text(json.dumps({"retained":len(retained),"denominator":40514,"revision":revision,
       "retention_by_lane":counts,"proof_sha256":{k:pin(getattr(a,k)) for k in ("ledger","render","cssom","physical")}},indent=2)+"\n")
    print(f"All {len(retained):,} prior original WPT CSS IDs retained on candidate: {counts}")
if __name__=="__main__":main()
