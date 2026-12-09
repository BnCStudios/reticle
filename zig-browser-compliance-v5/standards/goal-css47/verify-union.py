"""Seal the audited specified-value + rendered-WPT union without pooling source files or partial tests."""
import argparse,hashlib,importlib.util,json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
p=Path(__file__).resolve().with_name("cssom-exact.py")
spec=importlib.util.spec_from_file_location("cssom_exact",p)
q=importlib.util.module_from_spec(spec)
spec.loader.exec_module(q)
def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()
def main():
    a=argparse.ArgumentParser(description=__doc__)
    for n in ("prior","report","native","output"):
      a.add_argument("--"+n,type=Path,required=True)
    x=a.parse_args()
    b=json.loads(x.prior.read_bytes()); d=json.loads(x.report.read_bytes())
    assert b["denominator"]==d["population"]==40514
    assert b["wpt_revision"]==d["revision"]==q.REVISION and b["chromium_sha256"]==d["chromium_sha256"]==q.CHROME
    native=x.native.resolve(strict=True)
    assert d["native_sha256"]==sha(native)
    roster,stats,_=q.enrollment()
    original={r["id"]:r for r in roster}
    assert stats==d["statistics"] and set(original)=={r["id"] for r in d["results"]} and len(original)==d["admitted"]
    prev=set(b["verified_final_urls"]); assert len(prev)==191
    prior_claim=set(d["verified_ids"]); assert len(prior_claim)==d["verified_complete_fixtures"]
    candidates=[]
    roundtrip={}
    for r in d["results"]:
        k=r["id"]; core=original[k]
        assert all(core[f]==r[f] for f in ("id","path","blob","sha256","helpers","calls"))
        if k not in prior_claim:continue
        assert r["native_complete"] and r["chromium"]["status"]=="match"
        assert r["chromium"]["harness_status"]==0 and r["chromium"]["complete_names"] and r["chromium"]["all_requests_expected"]
        expected=r["calls"]; rc=r["chromium"]["tests"]; obs=r["native_observations"]
        assert len(expected)==len(rc)==len(obs)
        assert [t["name"] for t in rc]==[q.expected_name(c) for c in expected]
        assert all(t["status"]==0 for t in rc)
        assert all(q.assess(c,o)=="pass" for c,o in zip(expected,obs,strict=True))
        keys={(c["property"],o["serialized"]) for c,o in zip(expected,obs,strict=True) if o["status"]=="valid"}
        roundtrip.update(dict.fromkeys(keys))
        candidates.append((k,keys))
    keys=sorted(roundtrip)
    with ThreadPoolExecutor(max_workers=3) as pool:
        roundtrip=dict(zip(keys,pool.map(lambda k:q.native_query(native,k),keys),strict=True))
    confirmed={k for k,keys in candidates if all(roundtrip[i]=={"status":"valid","serialized":i[1]} for i in keys)}
    verified=prev|confirmed
    value=dict(wpt_revision=q.REVISION,chromium_sha256=q.CHROME,test_inventory=40514,prior_verified=len(prev),native_cssom_sha256=sha(native),
               separate_render_binary_sha256=b["native_sha256"],proxy_native_roundtrips_checked=len(roundtrip),
               cssom_tests_verified=len(confirmed),cssom_omitted_due_to_roundtrip=sorted(prior_claim-confirmed),
               unique_extra=len(confirmed-prev),verified=len(verified),verified_pct=100*len(verified)/40514,
               remaining_to_608=max(608-len(verified),0),verified_urls=sorted(verified),
               source_reports={"cssom":sha(x.report),"rendered":sha(x.prior)})
    print(f"{len(verified)}/40514 verified; {len(confirmed)} complete CSSOM with all native round-trips. {value['remaining_to_608']} remaining.")
    x.output.write_text(json.dumps(value,indent=2)+"\n")
if __name__=="__main__":main()
