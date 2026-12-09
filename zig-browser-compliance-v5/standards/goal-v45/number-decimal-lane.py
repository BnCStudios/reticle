"""Normalize actual final-harness Number decimal mode evidence for the v45 verifier."""
import hashlib
import json
from pathlib import Path
import subprocess

HERE=Path(__file__).resolve().parent
ROOT=next(p for p in HERE.parents if (p/"wide-test262-source").is_dir())
source=json.loads((HERE/"number-decimal-final.json").read_text())
final=ROOT/"wide-conformance-v45/final-engine/bin/zig-test262-subset"
assert hashlib.sha256(final.read_bytes()).hexdigest()==source["candidate_sha256"]
pin=source["test262_revision"]
repo=["git","-C",str(ROOT/"wide-test262-source")]

admitted={}
observed=[]
for r in source["exact"]:
    raw=subprocess.check_output(repo+["show",pin+":"+r["path"]])
    digest=hashlib.sha256(raw).hexdigest()
    blob=subprocess.check_output(repo+["rev-parse",pin+":"+r["path"]]).decode().strip()
    assert digest==r["bytes_sha256"]
    mode="non_strict" if r["mode"]=="sloppy" else r["mode"]
    d=admitted.setdefault(r["path"],dict(blob=blob,modes=[],sha256=digest,tags=["exact-native-number-format"]))
    assert mode not in d["modes"]
    d["modes"].append(mode)
    observed.append(dict(path=r["path"],mode=mode,id=r["path"]+"::"+mode,
                         zig="match" if r["candidate_match"] else "unsupported",
                         chromium="match" if not r["chromium"]["error"] and r["chromium"]["assertions"]>0 else "reference_error",
                         zig_observed=r["candidate"],chromium_observed=r["chromium"]))
verified=[path for path in admitted if all(r["zig"]==r["chromium"]=="match" for r in observed if r["path"]==path)]
assert len(verified)==23 and len(observed)==46
lane=dict(pin=pin,standalone=53832,native_sha256=source["candidate_sha256"],
          browser=dict(version=source["chromium_version"],sha256=source["chromium_sha256"]),
          admitted_details=admitted,results=observed,verified_all_required_modes=len(verified),verified_ids=sorted(verified),
          tracked_in_method_census=source["tracked_files"],out_of_profile=source["excluded"])
(HERE/"number-decimal-lane.json").write_text(json.dumps(lane,indent=2)+"\n")
