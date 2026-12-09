"""Verify exact original CSS Color evidence and rerun all native canonical round trips."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import sys

HERE=Path(__file__).resolve().parent
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report",type=Path,required=True)
    parser.add_argument("--native",type=Path,required=True)
    parser.add_argument("--output",type=Path,required=True)
    parser.add_argument("--context",action="store_true")
    a=parser.parse_args()
    script="color-cssom-context-replay.py" if a.context else "color-cssom-replay.py"
    sp=importlib.util.spec_from_file_location("replay-exact-color",HERE/script)
    r=importlib.util.module_from_spec(sp);sp.loader.exec_module(r)
    sys.path.insert(0,str(r.s.SOURCE/"tools"))
    import localpaths
    d=json.loads(a.report.read_bytes())
    digest=sha256(a.native.read_bytes()).hexdigest()
    assert d["native_sha256"]==digest and d["revision"]==r.s.REVISION and d["chromium_sha256"]==r.s.CHROME and d["denominator"]==40514
    canonical,excluded=r.candidates()
    assert excluded==d["excluded"]
    assert len(canonical)==d["enrolled"]==len(d["results"])
    live={}
    confirmed=[]
    for expected,observed in zip(canonical,d["results"],strict=True):
        assert all(observed[k]==v for k,v in expected.items())
        assert len(expected["calls"])==len(observed["observations"])
        native=[r.assess(x,y) for x,y in zip(expected["calls"],observed["observations"],strict=True)]
        assert native==observed["statuses"]
        if not observed["paired"]:continue
        chrome=observed["chromium"]
        assert chrome["harness_status"]==0 and chrome["all_requests_expected"] and chrome["complete_names"]
        assert all(n=="pass" for n in native) and all(t["status"]==0 for t in chrome["tests"])
        assert [t["name"] for t in chrome["tests"]]==[r.expected_name(c) for c in observed["calls"]]
        for query,result in zip(observed["calls"],observed["observations"],strict=True):
            if result["status"]=="valid":
                check={**query,"value":result["serialized"]}
                key=json.dumps([check["mode"],check["value"],check.get("width"),observed["context"]],sort_keys=True)
                live[key]=(check,observed["context"],result)
        confirmed.append(observed["id"])
    assert set(confirmed)==set(d["verified_urls"]) and len(confirmed)==d["paired"]
    calls=list(live.values())
    def replay(case):
        c,ctx,original=case
        return r.observe(a.native.resolve(),c,ctx)==original
    with ThreadPoolExecutor(3) as pool:
        passed=list(pool.map(replay,calls))
    assert all(passed), [(calls[i],v) for i,v in enumerate(passed) if not v]
    assert digest==sha256(a.native.read_bytes()).hexdigest()
    out=dict(verified_urls=confirmed,paired=len(confirmed),canonical_roundtrips=len(calls),wpt_revision=r.s.REVISION,
             native_sha256=digest,chromium_sha256=r.s.CHROME,source_report_sha256=sha256(a.report.read_bytes()).hexdigest())
    a.output.write_text(json.dumps(out,indent=2)+"\n")
    print(f"{len(confirmed)} exact whole originals and {len(calls)} independent native canonical round trips",flush=True)
if __name__=="__main__":main()
