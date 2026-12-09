"""Reconfirm the pinned v41 direct-function roster in all required classic modes."""
import argparse
from collections import defaultdict
from hashlib import sha256
import json
from pathlib import Path
import re
import sys

ROOT=Path(__file__).resolve().parent.parent
sys.path.insert(0,str(ROOT))
from verify_progress import expected_modes, CHROMIUM, PIN, TOTAL
from wide_js import META, inventory, all_blobs
from test262_modes_v16 import START, chromium_identity, run_browser, run_native, status, verify_harness

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("repo","harness","chromium","manifest","output"):
        p.add_argument("--"+key, type=Path, required=True)
    a=p.parse_args()
    manifest=json.loads(a.manifest.read_bytes())
    if sha256(a.manifest.read_bytes()).hexdigest()!="dfadfa57dc15e4d9ae53ea263d892e5430d82c813b478c0948f8098b1ce3ef4e" or manifest["test262_revision"]!=PIN:
        raise ValueError("Wrong audited direct-function enrollment")
    exe,version,chrome_sha=chromium_identity(a.chromium,"158.0.8127.107")
    if chrome_sha!=CHROMIUM:
        raise ValueError("Wrong browser")
    harness=a.harness.resolve(strict=True)
    verify_harness(str(harness))
    tree=dict(inventory(a.repo))
    choices=[(i["upstream_path"],tree[i["upstream_path"]]) for i in manifest["cases"]]
    fixtures=[];details={}
    for (path,blob,raw), old in zip(all_blobs(a.repo,choices),manifest["cases"],strict=True):
        digest=sha256(raw).hexdigest()
        src=raw.decode("utf-8")
        if digest!=old["sha256"] or path in details or START in src:
            raise ValueError("Unexpected fixture bytes")
        body=src[META.search(src).end():]
        if re.match(r"""\s*["']use strict["']""",body):
            raise ValueError("Top-level strict directive must remain first")
        modes=expected_modes(raw)
        expectation=["parse","SyntaxError"] if old["parse_negative"] else dict(assertions=old["assertions"])
        details[path]=dict(blob=blob,sha256=digest,modes=modes)
        fixtures.extend(dict(id=f"{path}#{mode}",path=path,mode=mode,source=src,expectation=expectation) for mode in modes)
    rows=[]
    for item,ref in zip(fixtures,run_browser(exe,fixtures),strict=True):
        e=item["expectation"]
        native=run_native(harness,item)
        # The common runner corroborates errors by reconstructing a Function
        # body. A top-level return is valid in that different grammar. Our
        # locked classic script roster knows those exact early errors, so use
        # the actual classic evaluation marker and exact SyntaxError instead.
        if item["path"].startswith("test/language/statements/return/") and e==["parse","SyntaxError"]:
            if ref["error"]=="SyntaxError" and not ref["entered"] and not ref["assertions"]:
                ref={**ref,"phase":"parse","classification":"classic-script-error-before-marker"}
        rows.append(dict(path=item["path"],mode=item["mode"],expectation=e,
                         chromium=status(ref,e,False),zig=status(native,e,True),
                         chromium_observed=ref,zig_observed=native))
    grouped=defaultdict(list)
    for row in rows:
        grouped[row["path"]].append(row)
    ids=sorted(k for k,v in grouped.items() if len(v)==len(details[k]["modes"])
        and all(r["zig"]==r["chromium"]=="match" for r in v))
    report=dict(pin=PIN,standalone=TOTAL,browser=dict(version=version,sha256=chrome_sha),
                native_sha256=sha256(harness.read_bytes()).hexdigest(),admitted_details=details,
                admitted_files=len(details),attempted_modes=len(rows),results=rows,
                verified_ids=ids,verified_all_required_modes=len(ids))
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
    print(f"{len(ids)}/{len(details)} frozen direct function paths, {len(rows)} modes")

if __name__=="__main__":
    main()
