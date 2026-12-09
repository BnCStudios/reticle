"""Final disjoint CSSOM witness check for staging; no fixture inference."""
import gzip,hashlib,json,sys
from pathlib import Path

def main(D,ledger):
 previous=json.loads(ledger.read_bytes())
 v60=set(previous["verified_urls"]); assert len(v60)==previous["verified"]==2282 and previous["denominator"]==40514
 r=json.load(gzip.open(D/"retention.json.gz")); prior=set()
 for k,n in [("specified",558),("computed",183),("color",27)]:
  a=r[k]; ids={x["id"] for x in a["results"]}
  assert len(ids)==len(a["results"])==a["retained"]==n and not a["lost"] and prior.isdisjoint(ids)
  assert a["native_sha256"]==hashlib.sha256((D/k).read_bytes()).hexdigest()
  assert all(x["passed"] for x in a["results"]); prior|=ids
 assert prior<=v60 and len(prior)==768
 paired=set(); cases=0; gaps=0
 for k,n,expected in [("specified",3,39),("computed",4,58)]:
  d=json.load(gzip.open(D/f"{k}-transforms.json.gz")); ids=set(d["new_verified_ids"])
  assert d["denominator"]==40514 and d["revision"]==r["revision"]==previous["revision"]
  assert d["native_sha256"]==r[k]["native_sha256"] and d["chromium_sha256"]==r["chromium_reference_sha256"]
  assert len(ids)==n and ids.isdisjoint(paired|v60)
  lane=0
  for row in d["results"]:
   c=row["fresh_chromium"]
   assert c["complete_names"] and c["all_requests_expected"] and c["harness_status"]==0
   assert len(row["calls"])==len(c["tests"])==c["expected_case_count"]==c["actual_case_count"]
   if row["id"] in ids:
    assert row["native_complete" if k=="specified" else "live_complete"] and c["status"]=="match" and all(t["status"]==0 for t in c["tests"])
    lane+=len(c["tests"])
   else:
    assert c["status"]=="reference_gap"
    gaps+=sum(t["status"]!=0 for t in c["tests"])
  assert lane==expected
  cases+=lane; paired|=ids
 assert len(paired)==7 and cases==97 and gaps==12
 print(f"{len(prior)} historical retained, {len(paired)} new pinned pairs / {cases} assertions, {gaps} stock disagreement assertions uncredited")

if __name__=="__main__": main(Path(sys.argv[1]),Path(sys.argv[2]))
