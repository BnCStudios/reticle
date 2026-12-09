"""Verify CSS WPT scorecard against exact pinned URLs and deduplicate modes."""
import argparse
from collections import Counter
import hashlib
import importlib.util
import json
from pathlib import Path
from typing import Any

HERE=Path(__file__).resolve().parent
s=importlib.util.spec_from_file_location("values_pinned_replay",HERE/"values-reftests.py")
values=importlib.util.module_from_spec(s);s.loader.exec_module(values)
wpt=values.wpt
KEYS=("test","test_blob","reference","reference_blob","url","operator")


def meta(decisions,names):
    for x in names:
        if x in decisions:return decisions[x]
    return None


def read_lane(p,resolved_native):
    raw=p.read_bytes()
    report=json.loads(raw)
    rev=meta(report,("revision","wpt_revision"))
    chrome=meta(report,("chromium_sha256","chromium_archived_sha256","browser_sha256"))
    if chrome is None:
        chrome=report.get("chromium",{}).get("sha256")
    binary=meta(report,("native_sha256","zig_sha256","candidate_sha256"))
    if (rev!=wpt.REVISION or chrome!=values.CHROME_SHA or
        (resolved_native is not None and binary!=resolved_native)):
        raise ValueError("lane pins do not match: "+str(p))
    profile=meta(report,("native_profile","profile"))
    if profile is None:profile=[]
    results={}
    attempted=set()
    for row in report["results"]:
        url=row["url"]
        if url in attempted:raise ValueError("ambiguous duplicate WPT URL in "+str(p))
        attempted.add(url)
        ref=meta(row,("fresh_chromium","chromium"))
        native=meta(row,("native","standards_body","zig"))
        if not isinstance(ref,dict) or not isinstance(native,dict):
            raise ValueError("missing structured WPT result in "+str(p))
        passes=ref.get("status")==native.get("status")=="pass"
        if "passed" in row and row["passed"]!=passes:
            raise ValueError("claimed WPT verdict disagrees: "+url)
        if not passes:continue
        for outcome in (ref,native):
            if {"test_rgb_sha256","reference_rgb_sha256","different_pixels"}<=outcome.keys():
                a,b=outcome["test_rgb_sha256"],outcome["reference_rgb_sha256"]
                different=outcome["different_pixels"]
                if type(different) is not int or different<0 or ((a==b)!=(different==0)) or ((different==0)!=(row["operator"]=="==")):
                    raise ValueError("invalid pixel relation for "+url)
        results[url]={k:row[k] for k in KEYS}
    expected=meta(report,("verified_urls","verified_ids"))
    if expected is not None and set(expected)!=set(results):
        raise ValueError("claimed URL set disagrees: "+str(p))
    return dict(bytes_sha256=hashlib.sha256(raw).hexdigest(),native_sha256=binary,native_profile=profile,executed=len(attempted)),results


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("git-tree","source","inventory","native","output"):p.add_argument("--"+k,type=Path,required=True)
    p.add_argument("--lane",type=Path,action="append",default=[])
    p.add_argument("--historical",type=Path,action="append",default=[])
    p.add_argument("--gate",action="store_true")
    a=p.parse_args()
    blobs=wpt.git_blobs(a.git_tree)
    inv=values.pin(a.inventory,blobs)
    known={r["url"]:r for r in inv["eligible"]}
    catalog={r["path"]:r["type"] for r in inv["files"]}
    binary=hashlib.sha256(a.native.read_bytes()).hexdigest()
    seen={}
    hashes={}
    proofs={}
    final=set()
    stages=[]
    for p,historical in [*((x,True) for x in a.historical),*((x,False) for x in a.lane)]:
        details,good=read_lane(p,None if historical else binary)
        fresh=0
        for url,row in good.items():
            if url in known:
                if row!=known[url]:raise ValueError("Sealed pair changed: "+url)
            else:
                validate_new(row,blobs,a.source,catalog)
            if url in seen and row!=seen[url]:raise ValueError("Overlapping lane pair changed: "+url)
            if url not in seen:fresh+=1
            seen[url]=row
            entry=proofs.setdefault(url,{**row,"attempts":[]})
            for side in ("test","reference"):
                path=row[side]
                if path not in hashes:
                    raw=wpt.verified_bytes(a.source/path,blobs[path])
                    hashes[path]=hashlib.sha256(raw).hexdigest()
                entry[side+"_sha256"]=hashes[path]
            entry["attempts"].append(dict(report=p.name,profile=details["native_profile"],
                                          native_sha256=details["native_sha256"],historical=historical))
            if not historical:final.add(url)
        stages.append(dict(report=p.name,**details,historical=historical,verified=len(good),new_unique=fresh))
    summary=dict(wpt_revision=wpt.REVISION,**values.full_inventory(inv),chromium_sha256=values.CHROME_SHA,
                 native_sha256=binary,verified_unique=len(seen),verified_on_final_native=len(final),
                 earlier_native_only=len(set(seen)-final),verified_pct=100*len(seen)/values.TOTAL,
                 lanes=stages,proof_by_url=proofs,verified_urls=sorted(seen),verified_final_urls=sorted(final),
                 remaining_to_608=max(0,608-len(seen)),remaining_to_608_final_native=max(0,608-len(final)))
    wpt.write_json(a.output,summary)
    print(json.dumps({k:v for k,v in summary.items() if k not in ("verified_urls","verified_final_urls","proof_by_url")},indent=2))
    return int(a.gate and len(final)<608)


def validate_new(row,blobs,source,catalog):
    # The pin includes the full variant denominator, not just the old safe
    # roster. A new URL is credited only against exact upstream manifest
    # semantics as well as exact test/ref file identities.
    if wpt.source_path(row["url"])!=row["test"] or catalog.get(row["test"])!="reftest":
        raise ValueError("new report contains wrong WPT variant")
    for k in ("test","reference"):
        if blobs[row[k]][1]!=row[k+"_blob"]:raise ValueError("new report changed Git file bytes")
        wpt.verified_bytes(source/row[k],blobs[row[k]])
    classes,_,variants,errors,records=wpt.load_catalog(source,{row["test"]:blobs[row["test"]]})
    if errors or classes.get(row["test"])!="reftest":raise ValueError("new manifest classification changed")
    possibilities=[r for r in records if r["url"]==row["url"]]
    if len(possibilities)!=1:raise ValueError("WPT URL variant changed")
    r=possibilities[0]
    if r["extras"] or [(wpt.source_path(ref),op) for ref,op in r["refs"]] != [(row["reference"],row["operator"])]:
        raise ValueError("WPT relation not an exact single reference")


if __name__=="__main__":
    raise SystemExit(main())
