"""Replay complete stock WPT computed-value variants against real native and Chromium engines."""
from __future__ import annotations
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import subprocess

HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("computed_opportunity",HERE/"computed-opportunity.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
s=m.s
BASELINES=HERE/"css-progress-v47-successor.json"
ROSTER=HERE/"computed-opportunity-v47.json"
REF=HERE/"computed-reference-v47.json"


def name(c):
    return "Property "+c["property"]+" value '"+c["specified"]+"'"+(" "+c["title"] if c["title"] else "")


def case_context(row):
    return {
        "viewport_width":1280,"viewport_height":720,"preferred_color_scheme":"light",
        "target_tag":row["target_tag"],"target_parent":row["target_parent"],
        "target_ancestry":row["target_ancestry"],"setup":row["setup"],
    }


def prepare(only_reference_positive=True, supported_secondary=False):
    audited=json.loads(ROSTER.read_bytes())
    ref=json.loads(REF.read_bytes())
    old=json.loads(BASELINES.read_bytes())
    if (audited["revision"]!=s.REVISION or ref["revision"]!=s.REVISION or old["wpt_revision"]!=s.REVISION or
            ref["chromium_sha256"]!=s.CHROME or ref["roster_sha256"]!=sha256(ROSTER.read_bytes()).hexdigest()):
        raise ValueError("Source or prior pin disagreement")
    reference_rows={r["id"]:r for r in ref["results"]}
    assert len(reference_rows)==83 and sum(r["chromium"]["status"]=="match" for r in reference_rows.values())==65
    prior=set(old["verified_urls"]);assert len(prior)==old["verified"]
    selected=[]
    for r in audited["results"]:
        primary=r["tier"].startswith("priority_")
        if not primary and not (supported_secondary and r["tier"]=="secondary_computed_implementation"):continue
        reference=reference_rows[r["id"]] if primary else None
        if primary and only_reference_positive and reference["chromium"]["status"]!="match":continue
        if r["id"] in prior or reference and any(reference[k]!=v for k,v in r.items()):raise ValueError("Duplicated or altered test")
        raw=s.verified_bytes(s.SOURCE/r["path"],("100644",r["blob"]))
        if sha256(raw).hexdigest()!=r["sha256"]:raise ValueError("Wrong fixture bytes")
        tier,checked=m.classify(raw)
        assert tier==r["tier"] and all(r[k]==v for k,v in checked.items())
        selected.append({**r,"context":case_context(r),"prior_reference":reference["chromium"]["status"] if reference else "not_attempted"})
    assert len(selected)==(65 if only_reference_positive else 83)+(99 if supported_secondary else 0)
    return selected,prior


def native_observation(exe,prop,specified,context_blob):
    req=prop.encode()+b"\0"+specified.encode()+b"\0"+context_blob
    try:
        proc=subprocess.run([str(exe)],input=req,capture_output=True,timeout=9)
        if proc.returncode or proc.stderr:
            return {"status":"native_error","exit":proc.returncode}
        value=json.loads(proc.stdout)
        if not isinstance(value,dict) or value.get("status") not in {"valid","pass","unsupported","invalid","computed"}:
            return {"status":"native_error","reason":"unexpected_result_schema","data":value}
        return value
    except (OSError,ValueError,subprocess.SubprocessError) as err:
        return {"status":"native_error","reason":type(err).__name__}


def assess(case,observation):
    status=observation["status"]
    if status in {"unsupported","native_error"}:return status
    if status=="invalid":return "mismatch"
    if observation.get("supported") is not True or observation.get("computed_property_exposed") is not True:
        return "support_not_verified"
    got=observation.get("computed")
    if not isinstance(got,str) or not got or got not in case["expected"]:
        return "mismatch"
    second=observation.get("computed_roundtrip")
    if not isinstance(second,str) or second!=got:
        return "roundtrip_unverified"
    return "pass"


def controls():
    cases={
      "numeric-computation":("opacity","calc(0.25 + 0.25)",["0.5"],[],True),
      "deliberate-wrong-computation":("opacity","calc(0.25 + 0.25)",["0.6"],[],False),
      "computed-relative-layout-free-length":("flex-basis","calc(10px + 0.5em)",["30px"],
                    [{"selector":"#target","property":"font-size","value":"40px","inline":False}],True),
      "computed-nonnegative-length-clamp":("flex-basis","calc(10px - 0.5em)",["0px"],
                    [{"selector":"#target","property":"font-size","value":"40px","inline":False}],True),
    }
    rows=[]
    for id,(prop,value,expect,setup,valid) in cases.items():
        header="<!doctype html>"+''.join('<script src="'+path+'"></script>' for path in m.HELPERS)
        style="".join(x["selector"]+"{"+x["property"]+":"+x["value"]+"}" for x in setup)
        code="test_computed_value("+",".join(json.dumps(x) for x in [prop,value,expect[0]])+");"
        raw=(header+"<style>"+style+"</style><div id=target></div><script>"+code+"</script>").encode()
        _,fixture=m.classify(raw)
        assert fixture["calls"]==[{"property":prop,"specified":value,"expected":expect,"title":""}]
        rows.append({"id":"/authored/"+id+".html","source":raw,"context":case_context(fixture),
                    "calls":fixture["calls"],"helpers":list(m.HELPERS),"should_match":valid})
    return rows


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native",type=Path)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--jobs",type=int,default=4,choices=range(1,7))
    p.add_argument("--include-reference-gaps",action="store_true")
    p.add_argument("--supported-secondary",action="store_true")
    a=p.parse_args()
    if a.supported_secondary and not a.native:p.error("Secondary fixtures require actual complete native results first")
    rows,prior=prepare(not a.include_reference_gaps,a.supported_secondary)
    chrome=a.chromium.resolve(strict=True)
    if sha256(chrome.read_bytes()).hexdigest()!=s.CHROME:raise ValueError("Wrong Chromium identity")
    authored=controls()
    if a.native:
        native=a.native.resolve(strict=True)
        build=sha256(native.read_bytes()).hexdigest()
        def encode(context):return json.dumps(context,sort_keys=True,ensure_ascii=False,separators=(",",":")).encode()
        keys=sorted({(c["property"],c["specified"],encode(r["context"])) for r in [*rows,*authored] for c in r["calls"]})
        with ThreadPoolExecutor(max_workers=a.jobs) as pexec:
            answers=dict(zip(keys,pexec.map(lambda k:native_observation(native,*k),keys),strict=True))
        for r in [*rows,*authored]:
            observations=[answers[(c["property"],c["specified"],encode(r["context"]))] for c in r["calls"]]
            statuses=[assess(c,o) for c,o in zip(r["calls"],observations,strict=True)]
            r.update(native=observations,native_case_status=statuses,native_complete=all(v=="pass" for v in statuses))
        if sha256(native.read_bytes()).hexdigest()!=build:raise ValueError("Native binary changed")
        print(json.dumps({"native_complete":sum(r["native_complete"] for r in rows),
          "native_cases":dict(Counter(v for r in rows for v in r["native_case_status"]))}),flush=True)
    else:build=None
    old_helpers,old_name=s.HELPERS,s.expected_name
    try:
        s.HELPERS=m.HELPERS;s.expected_name=name
        comparable=[r for r in rows if r["tier"].startswith("priority_") or r.get("native_complete")]
        fresh=s.chromium_run(chrome,comparable,authored)
    finally:s.HELPERS=old_helpers;s.expected_name=old_name
    for r in [*rows,*authored]:r["fresh_chromium"]=fresh.get(r["id"],{"status":"not_attempted_native_incomplete"})
    chromium_guard=all((c["fresh_chromium"]["status"]=="match")==c["should_match"] and
        c["fresh_chromium"].get("complete_names") is True and c["fresh_chromium"].get("all_requests_expected") is True
        and c["fresh_chromium"].get("harness_status")==0 for c in authored)
    positive_native=[r for r in authored if r["should_match"] and r.get("native_complete")]
    wrong=next(r for r in authored if not r["should_match"])
    right=next(r for r in authored if r["id"].endswith("/numeric-computation.html"))
    native_guard=bool(right.get("native_complete") and wrong.get("native_case_status")==["mismatch"])
    verified=sorted(r["id"] for r in rows if chromium_guard and native_guard and r.get("native_complete") and
        r["fresh_chromium"]["status"]=="match" and r["id"] not in prior)
    report={"revision":s.REVISION,"global_css_variants":40514,"scope":"Complete exact original computed-value WPT variants",
            "native_sha256":build,"chromium_sha256":s.CHROME,"census_sha256":sha256(ROSTER.read_bytes()).hexdigest(),
            "prior_reference_sha256":sha256(REF.read_bytes()).hexdigest(),
            "fresh_chromium":dict(Counter(r["fresh_chromium"]["status"] for r in rows)),
            "native_case_outcomes":dict(Counter(v for r in rows for v in r.get("native_case_status",[]))),
            "native_complete":sum(bool(r.get("native_complete")) for r in rows),
            "selected":len(rows),"official_helper_cases":sum(len(r["calls"]) for r in rows),
            "prior_unique":len(prior),"count_by_tier":dict(Counter(r["tier"] for r in rows)),
            "verified_by_tier":dict(Counter(r["tier"] for r in rows if r["id"] in verified)),
            "chromium_control_guard":chromium_guard,"native_control_guard":native_guard,
            "authored_positive_native_controls":len(positive_native),"verified_ids":verified,
            "verified_complete_fixtures":len(verified),"results":rows,
            "authored_controls":[{k:v for k,v in r.items() if k!="source"} for r in authored]}
    m.write_json(a.output,report)
    print(json.dumps({k:v for k,v in report.items() if k not in {"results","authored_controls","verified_ids"}}),flush=True)


if __name__=="__main__":main()
