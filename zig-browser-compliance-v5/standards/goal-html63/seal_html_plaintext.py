"""Extend the verified inert HTML tree ID set after rerunning all predecessor lanes."""
import argparse
import json
from pathlib import Path

from seal_html_census import PIN,CHROMIUM,legacy,load,merge


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for n in ("predecessor","expanded","document","fragment","unknown","plaintext","output"):
        p.add_argument("--"+n,type=Path,required=True)
    a=p.parse_args()
    proof={}
    def one(n):
        body,proof[n]=load(getattr(a,n))
        return body
    old=one("predecessor")
    assert old["revision"]==PIN and old["chromium_sha256"]==CHROMIUM
    previous=old["verified_source_sha256_by_id"]
    assert old["population"]==1973 and old["current_verified"]==len(previous)==1763
    broad=one("expanded")
    assert broad["revision"]==PIN and broad["chromium"]["sha256"]==CHROMIUM
    assert not broad["lost_ids"]
    identities={r["id"]:r["source_sha256"] for r in broad["excluded"]+broad["results"]}
    assert len(identities)==1973 and len(broad["files"])==62
    def matches(r,prefix):
        return all(r[k] is True for k in ("chromium_matches_upstream",
              prefix+"_matches_chromium",prefix+"_matches_upstream"))
    current={r["id"]:r["source_sha256"] for r in broad["results"] if matches(r,"candidate")}
    for name in ("document","fragment","unknown"):
        merge(current,legacy(one(name),name))
    assert current==previous,"Frozen predecessor IDs or hashes changed"
    extra=one("plaintext")
    assert extra["revision"]==PIN and extra["chromium"]["sha256"]==CHROMIUM
    assert extra["population"]==54 and extra["compared"]==52
    assert extra["baseline_three_way"]==24 and extra["candidate_three_way"]==47
    assert not extra["lost"] and not extra["native_distinct_disagreements"]
    assert len(extra["reference_splits"])==5 and len(extra["excluded"])==2
    assert extra["native_sha256"]==broad["native_sha256"]
    fresh={r["id"]:r["source_sha256"] for r in extra["results"] if matches(r,"candidate")}
    assert all(identities[k]==h and k not in current for k,h in fresh.items())
    assert len(fresh)==47 and len(extra["causal_fixed"])==23
    merge(current,fresh)
    assert len(current)==1810
    out=dict(revision=PIN,chromium_sha256=CHROMIUM,population=1973,previous_verified=1763,
             current_verified=len(current),retained=len(previous),added=len(fresh),
             percentage=100*len(current)/1973,causal_fixed=23,newly_measured_already_passing=24,
             scope="Pinned inert HTML tree constructions in verified projection lanes; not full HTML, active scripts or live APIs.",
             causal_fixed_ids=extra["causal_fixed"],plaintext_reference_splits=extra["reference_splits"],
             plaintext_excluded=extra["excluded"],proof_sha256=proof,
             native_sha256=extra["native_sha256"],verified_source_sha256_by_id=dict(sorted(current.items())))
    a.output.write_text(json.dumps(out,ensure_ascii=True,indent=2)+"\n")
    print(json.dumps({k:v for k,v in out.items() if k not in ("verified_source_sha256_by_id","proof_sha256","native_sha256")},indent=2))

if __name__=="__main__":
    main()
