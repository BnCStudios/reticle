#!/usr/bin/env python3
"""Separate preexisting passes, measured changes and no same-profile baseline."""
from collections import Counter, defaultdict
from hashlib import sha256
import argparse,gzip,json
from pathlib import Path

def load(path):
    raw=path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix==".gz" else raw),sha256(raw).hexdigest()

def key(q,r):
    if q.get("symbols2_sha256"):return ("NotoSymbols2",q["symbols2_sha256"])
    if q.get("math_sha256"):return ("NotoMath",q["math_sha256"])
    if "stock_result" in q:return ("ahem-canonical",)
    ahem=any(r.get(side+"_ahem") for side in ("test","reference"))
    all_ahem=all(r.get(side+"_ahem") for side in ("test","reference"))
    return (bool(q.get("profile_plain_noto")) and not all_ahem,
            bool(q.get("profile_plain_regular_only")) and not all_ahem,
            bool(q.get("profile_ahem_bold")) and ahem,
            bool(q.get("strict_ahem_role")) and ahem)

def identity(r):
    return tuple(r[k] for k in ("url","operator","test","reference","test_blob","reference_blob","test_sha256","reference_sha256","test_mime","reference_mime"))

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for f in ("sealed","baseline-ledger","baseline-renderer","output"):p.add_argument("--"+f,type=Path,required=True)
    p.add_argument("--baseline",type=Path,action="append",required=True)
    p.add_argument("--baseline-preflight",type=Path,action="append",default=[])
    p.add_argument("--baseline-compact",type=Path,action="append",default=[])
    p.add_argument("--candidate",nargs=2,action="append",metavar=("LANE","PROOF"),required=True)
    a=p.parse_args()
    ledger,ld=load(a.sealed)
    assert ledger["previous"]==2190 and ledger["denominator"]==40514
    baseline_ledger,previous_pin=load(a.baseline_ledger)
    assert previous_pin==ledger["proof_sha256"]["v59-ledger"]
    exact=sha256(a.baseline_renderer.read_bytes()).hexdigest()
    assert exact==baseline_ledger["integrated_renderer_sha256"]
    prior=baseline_ledger["proof_sha256"]["v58-ledger"]
    be={};histories={};history=defaultdict(list)
    for proof in a.baseline:
        q,d=load(proof)
        assert q["revision"]==ledger["revision"] and q["denominator"]==40514
        assert q["native_sha256"]==exact and q["chromium_sha256"]==ledger["chromium_sha256"] and q["prior_sha256"]==prior
        assert q["dispositions"]==dict(Counter(r["disposition"] for r in q["results"]))
        be[proof.name]=d
        histories[d]={r["url"]:r for r in q["results"]}
        for r in q["results"]:
            history[r["url"]].append((key(q,r),r,proof.name))
    for proof in a.baseline_preflight:
        q,d=load(proof)
        assert q["revision"]==ledger["revision"] and q["denominator"]==40514
        assert q["native_sha256"]==exact and q["chromium_sha256"]==ledger["chromium_sha256"]
        assert q["prior_sha256"] in {prior,previous_pin}
        assert q["admitted_count"]==sum(all(v=="admitted" for v in r["preflight"].values()) for r in q["results"])
        assert proof.name not in be
        be[proof.name]=d
        for r in q["results"]:
            if not all(v=="admitted" for v in r["preflight"].values()):
                history[r["url"]].append((key(q,r),dict(r, disposition="native_refused"),proof.name))
    compact=[]
    for proof in a.baseline_compact:
        q,d=load(proof)
        source=q["unabridged_report_sha256"]
        assert source in histories
        assert all(histories[source][r["url"]]==r for r in q["results"])
        compact.append({"file":proof.name,"sha256":d,"unabridged_report_sha256":source})
    counted=set(); details=[]
    for lane,path in a.candidate:
        q,d=load(Path(path))
        assert d==ledger["proof_sha256"][lane]
        assert q.get("native_sha256",q.get("renderer_sha256"))==ledger["integrated_renderer_sha256"]
        assert q.get("revision",q.get("wpt_revision"))==ledger["revision"]
        ids=set(ledger["added_by_lane"][lane]); assert ids.isdisjoint(counted)
        rows=q["results"] if "results" in q else [q["stock_result"]]
        for r in rows:
            id=r["url"]
            if id not in ids:continue
            assert r["native"]["status"]==r["chromium"]["status"]=="pass"
            counted.add(id)
            seen=history.get(id,[])
            assert all(identity(b)==identity(r) for _,b,_ in seen)
            comparable=[(b,f) for k,b,f in seen if k==key(q,r)]
            previously=[(b,f) for _,b,f in seen if b["disposition"]=="both_match_upstream_relationship"]
            if previously:
                label="previously_verified_in_tested_profile"
            elif comparable and all(b["disposition"]=="native_refused" for b,_ in comparable):
                label="baseline_admission_refused"
            elif comparable and all(b.get("native",{}).get("status")=="mismatch" for b,_ in comparable):
                label="baseline_native_pixel_mismatch"
            elif comparable:
                label="baseline_other_unverified"
            else:
                label="no_comparable_baseline_observation"
            details.append({"url":id,"lane":lane,"kind":label,
                "comparable_baseline":[{"proof":f,"disposition":b["disposition"],"preflight":b["preflight"]} for b,f in comparable]})
        assert ids<=counted
    out=dict(revision=ledger["revision"],denominator=40514,baseline_native_sha256=exact,
            final_native_sha256=ledger["integrated_renderer_sha256"],final_ledger_sha256=ld,
            predecessor_ledger_sha256=previous_pin,baseline_screening_prior_sha256=prior,baseline_proof_sha256=be,baseline_compact_proof=compact,
            classifications=dict(Counter(r["kind"] for r in details)),results=sorted(details,key=lambda r:r["url"]),
            render_additions=len(counted),unclassified_nonrender_additions=ledger["added"]-len(counted),
            caution="Baseline-tested existing passes are separated. No comparable baseline status is not evidence of a new behavior.")
    a.output.write_bytes(gzip.compress((json.dumps(out,sort_keys=True,separators=(",",":"))+"\n").encode(),mtime=0))
    print(out["classifications"])
if __name__=="__main__":main()
