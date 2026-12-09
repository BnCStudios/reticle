"""Seal per-ID HTML coverage and separate comparator expansion from fixes."""
import argparse
from hashlib import sha256
from pathlib import Path
import gzip
import json

PIN="87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CHROMIUM="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
NAMES=("document","fragment","unknown")
LEGACY=("zig-browser-compliance-v5/standards/wide_html_report_v23.json",
        "zig-browser-compliance-v5/standards/html-fragments-v19.json",
        "zig-browser-html-oracle-v6/tests/unknown-wpt-v56.json")
LIMIT=1973

def load(path):
    raw=path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix==".gz" else raw),sha256(raw).hexdigest()

def merge(dst, src):
    for i,h in src.items():
        assert i not in dst or dst[i]==h,(i,h)
        dst[i]=h

def legacy(document,name):
    keys=("zig_chrome","zig_upstream","chrome_upstream") if name=="unknown" else (
        "zig_matches_chromium","zig_matches_upstream","chromium_matches_upstream")
    rows=document.get("cases",document.get("results"))
    assert document["source_revision"]==PIN and len({r["id"] for r in rows})==len(rows)
    reference=document.get("chromium_executable_sha256") or document["chromium"]["launcher_sha256"]
    assert reference==CHROMIUM
    return {r["id"]:r.get("source_sha256",r.get("sha256")) for r in rows if
            r["status"]=="compared" and all(r.get(k) is True for k in keys) and
            (name!="unknown" or "git_blob" in r)}

def main():
    a=argparse.ArgumentParser(description=__doc__)
    for n in ("release","expanded","current-document","current-fragment","current-unknown","output"):
        a.add_argument(f"--{n}",required=True,type=Path)
    x=a.parse_args()
    broad,digest=load(x.expanded)
    assert broad["revision"]==PIN and broad["chromium"]["sha256"]==CHROMIUM
    assert broad["population"]==LIMIT and len(broad["files"])==62
    assert not broad["lost_ids"]
    roots, historical,current = {"expanded":digest},{},{}
    for name,rel,total in zip(NAMES,LEGACY,(1105,172,50),strict=True):
        before,roots[f"released-{name}"]=load(x.release/rel)
        after,roots[f"replayed-{name}"]=load(getattr(x,f"current_{name}"))
        a1,a2=legacy(before,name),legacy(after,name)
        assert a1==a2 and len(a1)==total,(name,len(a1),len(a2))
        merge(historical,a1)
        merge(current,a2)
    assert len(historical)==1326 and historical==current
    rows=broad["results"]
    whole=broad["excluded"]+rows
    identities={r["id"]:r["source_sha256"] for r in whole}
    assert len(whole)==len(identities)==LIMIT
    assert all(identities[i]==h for i,h in historical.items())
    baseline={r["id"]:r["source_sha256"] for r in rows if all(r[k] is True for k in
        ("baseline_matches_upstream","baseline_matches_chromium","chromium_matches_upstream"))}
    now={r["id"]:r["source_sha256"] for r in rows if all(r[k] is True for k in
        ("candidate_matches_upstream","candidate_matches_chromium","chromium_matches_upstream"))}
    causal=sorted(now.keys()-baseline.keys())
    assert len(now)==1754 and len(baseline)==1752 and causal==broad["causally_added_ids"]
    assert not (historical.keys() & set(causal)) and baseline.keys()<=now.keys()
    merge(current,now)
    assert len(current)==1763
    measured=sorted(current.keys()-historical.keys()-set(causal))
    output={"revision":PIN,"chromium_sha256":CHROMIUM,"population":LIMIT,
            "scope":"Exact distinct three-way inert HTML tree-projection cases across audited cohorts; not full HTML/spec, all nodes or live browser APIs.",
            "previous_verified":len(historical),"current_verified":len(current),"retained":len(historical),
            "added":len(current)-len(historical),"newly_measured_already_passing":len(measured),
            "causal_fixed":len(causal),"percentage":100*len(current)/LIMIT,
            "expanded_profile":broad["stats"],"expanded_excluded":broad["excluded_counts"],
            "expanded_reference_splits":broad["reference_splits"],"proof_sha256":roots,
            "legacy_only_retained":sorted(historical.keys()-now.keys()),
            "causal_ids":causal,"newly_measured_ids":measured,
            "previous_source_sha256_by_id":dict(sorted(historical.items())),
            "verified_source_sha256_by_id":dict(sorted(current.items()))}
    x.output.write_text(json.dumps(output,indent=2)+"\n",encoding="utf-8")
    print(json.dumps({k:output[k] for k in ("previous_verified","current_verified","retained","added","newly_measured_already_passing","causal_fixed","percentage")},indent=2))

if __name__=="__main__":
    main()
