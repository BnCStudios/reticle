"""Replay the frozen parsed fixture set in every metadata-required script mode."""
import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from wide_js import META, PIN, all_blobs, classify, inventory
from test262_modes_v16 import START, chromium_identity, run_browser, run_native, status, verify_harness

CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FROZEN_SOURCE = "399 enrolled script fixtures; unchanged pinned bytes, all classic modes where metadata permits"

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("repo","harness","chromium","frozen","output"):
        p.add_argument("--"+name,type=Path,required=True)
    a=p.parse_args()
    b=json.loads(a.frozen.read_bytes())
    if b["revision"]!=PIN or b["paired_matches"]!=399 or len(b["eligible_cases"])!=399:
        raise ValueError("Wrong enrollment")
    exe,version,sha=chromium_identity(a.chromium, "158.0.8127.107")
    if sha!=CHROME:
        raise ValueError("Wrong browser")
    harness=a.harness.resolve(strict=True)
    verify_harness(harness)
    tree=dict(inventory(a.repo))
    fixtures=[]; details={}
    for (path,blob,raw), old in zip(all_blobs(a.repo,[(r["path"],r["blob"]) for r in b["eligible_cases"]]),
                                    b["eligible_cases"],strict=True):
        digest=hashlib.sha256(raw).hexdigest()
        if tree.get(path)!=blob or digest!=old["sha256"] or path in details:
            raise ValueError("Unexpected original bytes")
        source,n,negative=classify(raw)
        expectation=negative or {"assertions":n}
        if expectation!=old["expectation"] or START in source or re.search(r"""["']use strict["']""",source):
            raise ValueError("Frozen expectation/gating changed")
        import yaml
        header=yaml.safe_load(META.search(source)[1])
        flags=set(header.get("flags") or ())-{"generated"}
        modes=["non_strict","strict"] if not flags else {"noStrict":["non_strict"],"onlyStrict":["strict"]}.get(next(iter(flags)))
        if modes is None or len(flags)>1:
            raise ValueError("Unproved flags")
        details[path]=dict(blob=blob,sha256=digest,modes=modes)
        fixtures.extend(dict(id=f"{path}#{mode}",path=path,mode=mode,source=source,expectation=expectation) for mode in modes)
    rows=[]
    for i in range(0,len(fixtures),80):
        batch=fixtures[i:i+80]
        for item,ref in zip(batch,run_browser(exe,batch),strict=True):
            native=run_native(harness,item)
            e=item["expectation"]
            rows.append(dict(path=item["path"],mode=item["mode"],expectation=e,
                             chromium=status(ref,e,False),zig=status(native,e,True),
                             chromium_observed=ref,zig_observed=native))
    grouped=defaultdict(list)
    for row in rows:
        grouped[row["path"]].append(row)
    ids=sorted(k for k,v in grouped.items()
        if sorted(r["mode"] for r in v)==sorted(details[k]["modes"])
        and all(r["zig"]==r["chromium"]=="match" for r in v))
    report=dict(pin=PIN,standalone=len([p for p in tree if not p.endswith("_FIXTURE.js")]),
                browser=dict(version=version,sha256=sha), native_sha256=hashlib.sha256(harness.read_bytes()).hexdigest(),
                admitted_details=details, admitted_files=len(details),attempted_modes=len(rows),results=rows,
                verified_ids=ids,verified_all_required_modes=len(ids), scope=FROZEN_SOURCE)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
    print(f"{len(ids)}/{len(details)} frozen exact files ({len(rows)} modes)",flush=True)

if __name__=="__main__":
    main()
