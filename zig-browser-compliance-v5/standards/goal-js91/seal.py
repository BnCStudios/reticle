"""Seal the paired stock proof, retention and exact append-only Test262 ledger."""
import gzip
import hashlib
import json
import sys
from pathlib import Path
d=Path(sys.argv[1])
stage=Path(sys.argv[2])
x=json.loads((d/"optional-chains-pinned-replay.json").read_bytes())
ret=json.loads((d/"retention.json").read_bytes())
old=json.loads(gzip.decompress((d/"prior.json.gz").read_bytes()))
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
assert old["revision"]==x["revision"]==ret["source_commit"]
assert old["population"]==53832 and old["verified"]==8354 and ret["population"]==old["verified"]
assert ret["counts"]["unchanged"]==ret["modes"]==16573 and ret["changes"]==[]
assert ret["candidate_sha256"]==x["binaries"]["candidate"]==sha(d/"candidate/test262")
assert ret["baseline_sha256"]==x["binaries"]["baseline"]==sha(d/"baseline/test262")
new=x["candidate_passes"]
actual_changes=x["new_both_mode_passes"]
assert not (set(old["verified_paths"]) & set(new)) and len(new)==48
assert not x["lost_both_mode_passes"] and len(actual_changes)==32
union=sorted(set(old["verified_paths"])|set(new))
assert len(union)==8402
n=sum(r["candidate_match"] and r["path"] in new for r in x["results"])
assert n==90
gz=lambda p,obj:(stage/p).write_bytes(gzip.compress((json.dumps(obj,sort_keys=True,separators=(",",":"))+"\n").encode(),mtime=0))
gz("exact.json.gz",x)
(stage/"exact-new-ids.txt").write_text("\n".join(new)+"\n")
(stage/"new-behavior-ids.txt").write_text("\n".join(actual_changes)+"\n")
(stage/"retention.json").write_bytes((d/"retention.json").read_bytes())
rec=dict(revision=old["revision"],population=53832,verified=len(union),pct=100*len(union)/53832,
         previous=8354,added=len(new),new_native_behavior=len(actual_changes),new_measured_existing=len(new)-len(actual_changes),added_modes=n,
         prior_ledger_sha256=sha(d/"prior.json.gz"),new_evidence_sha256=sha(stage/"exact.json.gz"),
         raw_differential_sha256=sha(stage/"retention.json"),
         chromium_sha256=x["chromium_sha256"],native_test_harness_sha256=x["binaries"]["candidate"],
         source_sha256=sha(d/"candidate/src/vm.zig"),
         prior_raw_mode_differential=ret["modes"],prior_raw_diagnostic_changes=0,prior_raw_diagnostic_successes=ret["counts"]["old_error:None"],
         scope="Whole unmodified pinned Test262 originals in every required mode against Chromium 158. Historical exact ledger preserved by raw-mode differential, not full historical cohort re-admission.",
         verified_paths=union,new_paths=new)
gz("release-js-v91.json.gz",rec)
print(rec["verified"],rec["population"],rec["pct"],sha(stage/"release-js-v91.json.gz"))
