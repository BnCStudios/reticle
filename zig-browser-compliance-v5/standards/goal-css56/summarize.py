#!/usr/bin/env python3
"""Distinguish baseline discoveries from genuine deltas on identical replays."""
import argparse
from collections import Counter
import gzip,json
from hashlib import sha256
from pathlib import Path

def read(path):
    raw=Path(path).read_bytes()
    return sha256(raw).hexdigest(),json.loads(gzip.decompress(raw) if path.endswith(".gz") else raw)

def summarize(baseline,candidate,old_ledger):
    a,old=read(baseline);b,new=read(candidate);p,ledger=read(old_ledger)
    assert old["denominator"]==new["denominator"]==ledger["denominator"]==40514
    for label in ("revision","inventory_sha256","chromium_sha256","exclusive_static_equal_leaf_census","refusals"):
        assert old[label]==new[label],label
    assert new["prior_sha256"]==p
    prior=set(ledger["verified_urls"])
    key=lambda rows:{r["url"]:r for r in rows}
    old_rows=key(old["results"]);new_rows=key(new["results"]);assert set(old_rows)==set(new_rows)
    for url in old_rows:
        n=new_rows[url];o=old_rows[url]
        assert all(o[k]==n[k] for k in ("test","reference","test_sha256","reference_sha256","test_blob","reference_blob","operator","test_mime","reference_mime","test_ahem","reference_ahem")),url
    then=set(old["new_verified_ids"]);now=set(new["new_verified_ids"])
    assert not (then|now)&prior
    def known(sets):
        return sorted([u for u in sets if new_rows[u]["disposition"]=="both_match_upstream_relationship"])
    discovered=known(now&then);implemented=known(now-then)
    assert len(discovered)+len(implemented)==len(now)
    counts=Counter(n["disposition"] for n in new_rows.values())
    return dict(revision=new["revision"],denominator=new["denominator"],chromium_sha256=new["chromium_sha256"],
                inventory_sha256=new["inventory_sha256"],baseline_sha256=old["native_sha256"],native_sha256=new["native_sha256"],
                baseline_proof_sha256=a,final_proof_sha256=b,baseline_ledger_sha256=p,
                eligible_static_equal_leaf=new["exclusive_static_equal_leaf_census"],selected_exact_originals=len(new_rows),
                cohort_native_admissions=sum(n["disposition"]!="native_refused" for n in new_rows.values()),
                dispositions=counts,new_verified_ids=sorted(now),
                preexisting_newly_measured=discovered,new_pass_relative_to_same_profile=implemented,
                lost_baseline_only_discoveries=sorted(then-now),
                pass_families=Counter(new_rows[u]["group"] for u in now))

if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("baseline");cli.add_argument("final");cli.add_argument("prior")
    cli.add_argument("output",type=Path);a=cli.parse_args()
    result=summarize(a.baseline,a.final,a.prior)
    a.output.write_text(json.dumps(result,sort_keys=True,indent=2)+"\n")
    print({k:v for k,v in result.items() if not k.endswith("ids") and not isinstance(v,list)})
