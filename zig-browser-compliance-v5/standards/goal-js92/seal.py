"""Seal exact stock Symbol proof and append completed IDs to the v91 ledger."""
import collections, gzip, hashlib, json, sys
from pathlib import Path
d=Path(sys.argv[1]); stage=Path(sys.argv[2])
load=lambda p: json.loads(p.read_bytes())
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
x=load(d/"symbols-pinned-replay.json"); ret=load(d/"retention.json")
prev=d/"prior.json.gz"
old=json.loads(gzip.decompress(prev.read_bytes()))
assert old["revision"]==x["revision"]==ret["source_commit"]
assert old["population"]==53832 and old["verified"]==8402 and ret["population"]==old["verified"]
assert sha(prev)==ret["prior_sha256"]==x["prior_8402_ledger_sha256"]
assert ret["counts"]["unchanged"]==ret["modes"]==16663 and ret["changes"]==[]
assert ret["candidate_sha256"]==x["binaries"]["candidate"]==sha(d/"candidate/test262")
assert ret["baseline_sha256"]==x["binaries"]["baseline"]==sha(d/"baseline/test262")
new=x["candidate_passes"]; genuine=x["new_both_mode_passes"]
assert not (set(old["verified_paths"]) & set(new)) and not x["lost_both_mode_passes"]
assert new==genuine and x["baseline_passes"]==[]
union=sorted(set(old["verified_paths"])|set(new))
assert len(union)==old["verified"]+len(new)
modes=sum(r["candidate_match"] and r["path"] in new for r in x["results"])
gz=lambda p,obj:(stage/p).write_bytes(gzip.compress((json.dumps(obj,sort_keys=True,separators=(",",":"))+"\n").encode(),mtime=0))
gz("exact.json.gz",x)
(stage/"exact-new-ids.txt").write_text("\n".join(new)+"\n")
(stage/"retention.json").write_bytes((d/"retention.json").read_bytes())
rec=dict(revision=old["revision"],population=53832,verified=len(union),pct=100*len(union)/53832,
    previous=8402,added=len(new),new_native_behavior=len(genuine),added_modes=modes,
    prior_ledger_sha256=sha(prev),new_evidence_sha256=sha(stage/"exact.json.gz"),
    raw_differential_sha256=sha(stage/"retention.json"),
    chromium_sha256=x["chromium_sha256"],native_test_harness_sha256=x["binaries"]["candidate"],
    source_sha256={k:sha(d/"candidate/src"/k) for k in ("vm.zig","object_heap.zig","cli.zig")},
    prior_raw_mode_differential=ret["modes"],prior_raw_diagnostic_changes=0,prior_raw_diagnostic_successes=ret["counts"]["old_error:None"],
    scope="Whole unmodified pinned Test262 originals in every required mode against Chromium 158. Historical exact ledger preserved by raw-mode differential, not full historical cohort re-admission.",
    verified_paths=union,new_paths=new)
gz("release-js-v92.json.gz",rec)
print(rec["verified"],rec["population"],rec["pct"],len(new),modes,sha(stage/"release-js-v92.json.gz"))
print(collections.Counter('/'.join(p.split('/')[1:3]) for p in new))
