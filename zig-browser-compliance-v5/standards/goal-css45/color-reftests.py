"""Exact original CSS Color WPT paint relationship replay, detached engines."""
from argparse import ArgumentParser
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
import importlib.util
import re
from pathlib import Path
import json
import subprocess
from tempfile import TemporaryDirectory

spec=importlib.util.spec_from_file_location("shared_reftest_vetter", Path(__file__).with_name("values-reftests.py"))
shared=importlib.util.module_from_spec(spec)
spec.loader.exec_module(shared)
wpt=shared.wpt
ROOT=next(p for p in Path(__file__).resolve().parents if (p/"wpt-css-corpus-v12").is_dir())
CHROME=next((ROOT/"chromium-reference-local/browsers").rglob("chrome-headless-shell-linux64/chrome-headless-shell"))
SOURCE=ROOT/"wpt-css-corpus-v12"/("wpt-"+wpt.REVISION)
GIT=ROOT/"chromium-reference-local/wpt-official-v7/source"
INVENTORY=ROOT/"wide-conformance-v16/css-inventory-v15.json"
CORE_COLOR=re.compile(r"(?i)(?<![-a-z])(?:lab|lch|oklab|oklch|color)\s*\(")
PROFILE=("--certify-static","--standards-body-flow")

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def main():
    p=ArgumentParser(description=__doc__)
    for key in ("baseline","candidate","output"):
        p.add_argument("--"+key,type=Path,required=True)
    p.add_argument("--all",action="store_true")
    p.add_argument("--persistent",action="store_true")
    p.add_argument("--name-pattern",default=None)
    p.add_argument("--retained-from",type=Path,action="append",default=[])
    p.add_argument("--jobs",type=int,default=6,choices=range(1,9))
    a=p.parse_args()
    binary_pin=digest(a.candidate)
    baseline_pin=digest(a.baseline)
    blobs=wpt.git_blobs(GIT)
    inv=shared.pin(INVENTORY,blobs)
    wpt.css_references_network=shared.safe_css_comments
    shared.FAMILIES={"css-color"}
    admitted,existing,excluded,all_count=shared.get_cohort(SOURCE,blobs,inv)
    selected=[r for r in admitted if a.all or CORE_COLOR.search(wpt.verified_bytes(SOURCE/r["test"],blobs[r["test"]]).decode())]
    if a.retained_from:
        archived={}
        for path in a.retained_from:
            proof=json.loads(path.read_bytes())
            if proof["wpt_revision"]!=wpt.REVISION or proof["inventory_sha256"]!=shared.PIN:
                raise ValueError("not an exact matching retained WPT scope")
            for row in proof["results"]:
                if row["paired"]=="both_match_upstream_relationship":
                    previous=archived.setdefault(row["url"],row)
                    if any(previous[k]!=row[k] for k in ("test_blob","reference_blob","operator")):
                        raise ValueError("conflicting fixture witnesses")
        selected=[r for r in selected if r["url"] in archived]
        if {r["url"] for r in selected}!=set(archived):
            raise ValueError("incomplete retained roster")
        for row in selected:
            if any(archived[row["url"]][k]!=row[k] for k in ("test_blob","reference_blob","operator")):
                raise ValueError("retained fixture drift")
    if a.name_pattern:
        names=re.compile(a.name_pattern)
        selected=[r for r in selected if names.search(Path(r["test"]).name)]
    print(f"{all_count} classified reftest URLs; {len(admitted)} safe; {len(selected)} targeted",flush=True)
    browser,version,sha=shared.chromium_identity(CHROME,wpt.CHROMIUM)
    server,worker,pages=wpt.serve()
    try:
        def native_only(binary,row):
            results=shared.attempt(row,SOURCE,blobs,browser,binary.resolve(),Path("/usr/bin/inkscape"),
                                   server,pages,PROFILE,{},True,True)
            return results["zig"]

        def one(row):
            before=native_only(a.baseline,row)
            if a.persistent:
                after=native_only(a.candidate,row)
                status="pending_persistent_capture" if "pass" in (before["status"], after["status"]) else "not_attempted_after_native_nonpass"
                return dict(row, baseline=before,zig=after,chromium=dict(status=status), paired="unscored")
            r=wpt.run_pair(row,SOURCE,blobs,browser,a.candidate.resolve(),Path('/usr/bin/inkscape'),server,pages,native_args=PROFILE)
            return dict(r,baseline=before)
        with ThreadPoolExecutor(a.jobs) as workers:
            rows=list(workers.map(one,selected))
        if a.persistent:
            shared.persistent_reference(rows,SOURCE,blobs,browser,server,pages)
        for r in rows:
            ref=r["chromium"]["status"]
            old=r["baseline"]["status"]
            new=r["zig"]["status"]
            r["baseline_paired"]=("both_match_upstream_relationship" if old==ref=="pass"
                                  else "native_mismatch" if old=="mismatch" and ref=="pass" else "unscored")
            r["paired"]=("both_match_upstream_relationship" if new==ref=="pass"
                          else "native_mismatch" if new=="mismatch" and ref=="pass" else "unscored")
    finally:
        server.shutdown();server.server_close();worker.join()
    status="both_match_upstream_relationship"
    gained=[r["url"] for r in rows if r["paired"]==status and r["baseline_paired"]!=status]
    lost=[r["url"] for r in rows if r["baseline_paired"]==status and r["paired"]!=status]
    refs=dict(Counter(r["chromium"]["status"] for r in rows))
    baseline=dict(Counter(r["baseline_paired"] for r in rows))
    candidate=dict(Counter(r["paired"] for r in rows))
    if digest(a.candidate)!=binary_pin or digest(a.baseline)!=baseline_pin:
        raise ValueError("native executable changed during replay")
    evidence=dict(wpt_revision=wpt.REVISION,inventory_sha256=shared.PIN,denominator=40514,
                  browser=dict(version=version,sha256=sha),chromium_sha256=sha,native_profile=PROFILE,
                  candidate_sha256=binary_pin,baseline_sha256=baseline_pin,
                  classified_color_reftests=all_count,admitted=len(admitted),selected=len(selected),
                  excluded=dict(excluded),unselected=len(admitted)-len(selected),chromium=refs,
                  baseline=baseline,candidate=candidate,gained=gained,lost=lost,
                  verified_urls=sorted(r["url"] for r in rows if r["paired"]==status),results=rows)
    wpt.write_json(a.output,evidence)
    print(f"baseline {baseline}, candidate {candidate}; gained {gained}, lost {lost}",flush=True)
    return 2 if lost else 0

if __name__=="__main__": raise SystemExit(main())
