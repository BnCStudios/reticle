"""Fresh exact sandboxed Chromium replay, including stateful computed WPT helpers.

Requires successful native state at every call; no projection and no reset of
inline declarations between different properties. Single-property original
calls still clear/reset that single declaration, as the official helper does.
"""
import argparse, collections, concurrent.futures, hashlib, importlib.util, json
from pathlib import Path
D=Path(__file__).resolve().parent
P=D.parent/"goal-css47/computed-exact.py"
spec=importlib.util.spec_from_file_location("stock_computed",P)
base=importlib.util.module_from_spec(spec);spec.loader.exec_module(base)
m=base.m; s=m.s
T={"multiple_properties_require_state","closed_unclassified_property_semantics","needs_reviewed_author_context"}
state_groups=[
 {"border-radius","border-top-left-radius","border-top-right-radius","border-bottom-left-radius","border-bottom-right-radius"},
 {"border-style","border-block-style","border-inline-style","border-top-style","border-right-style","border-bottom-style","border-left-style","border-block-start-style","border-block-end-style","border-inline-start-style","border-inline-end-style"},
 {"overflow","overflow-x","overflow-y","overflow-inline","overflow-block"},
 {"grid-area","grid-column","grid-column-start","grid-column-end","grid-row","grid-row-start","grid-row-end"},
]
for name in ("scroll-margin","scroll-padding","margin","padding","inset"):
    state_groups.append({name}|{name+"-"+side for side in ("top","right","bottom","left","block","inline","block-start","inline-start","block-end","inline-end")})
def exact_extra():
    d=json.loads(base.ROSTER.read_bytes());old=json.loads(base.BASELINES.read_bytes()); prior=set(old["verified_urls"])
    assert d["revision"]==s.REVISION and old["wpt_revision"]==s.REVISION
    out=[]
    rejected=collections.Counter()
    for row in d["results"]:
        if row["tier"] not in T:continue
        if row["id"] in prior: raise ValueError("Previously scored case overlapping expansion")
        raw=s.verified_bytes(s.SOURCE/row["path"],("100644",row["blob"]))
        if hashlib.sha256(raw).hexdigest()!=row["sha256"]:raise ValueError("wrong bytes")
        tier,checked=m.classify(raw)
        if tier!=row["tier"] or any(row[k]!=v for k,v in checked.items()):raise ValueError("unsealed census row")
        f=m.Fixture(raw)
        if len(row["properties"])>1 and not any(set(row["properties"])<=group for group in state_groups):
            rejected["unproved_state_group"]+=1;continue
        # No new stylesheet selectors or active content are admitted. These
        # declarations can only exercise the native definite-block measurement
        # branch and may still be refused by the engine for each property.
        old_setup=m.SIMPLE_SETUP
        try:
            m.SIMPLE_SETUP=old_setup|{"position","width","will-change"}
            setup,_=m.static_context(f.setup)
        except m.Refusal:
            rejected["unproved_context"]+=1;continue
        finally:
            m.SIMPLE_SETUP=old_setup
        if any(x["selector"]=="#target" and x["property"] in row["properties"] and x["inline"] for x in setup):
            rejected["initial_inline_state_not_closed"]+=1;continue
        out.append({**row,"context":base.case_context({**row,"setup":setup})})
    return out,rejected
def with_actual_state(exe,row,history_source="official"):
    use_history=len(row["properties"])>1
    h=[]
    obs=[]; statuses=[]
    for c in row["calls"]:
        if "blocked_by_prior_state" in statuses or (use_history and statuses and statuses[-1]!="pass"):
            obs.append({"status":"unsupported","reason":"blocked_by_prior_state"});statuses.append("blocked_by_prior_state");continue
        ctx=dict(row["context"])
        if use_history:ctx["inline_history"]=h
        o=base.native_observation(exe,c["property"],c["specified"],json.dumps(ctx,sort_keys=True,ensure_ascii=False,separators=(",",":")).encode())
        status=base.assess(c,o);obs.append(o);statuses.append(status)
        if use_history and status=="pass":
            # Official helper clears/sets the successful resolved read for
            # roundtrip when it differs. If it is equal, the original input is
            # still the exact value in DOM. Also independently replay all
            # original prior specified values as a conservative countercheck.
            history_value=c["specified"] if history_source=="specified" else o["computed"]
            h.append({"property":c["property"],"value":history_value})
    return {**row,"native":obs,"native_case_status":statuses,"native_complete":all(status=="pass" for status in statuses)}
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native",type=Path,required=True);p.add_argument("--chromium",type=Path,required=True);p.add_argument("--output",type=Path,required=True)
    a=p.parse_args(); exe=a.native.resolve(strict=True);chrome=a.chromium.resolve(strict=True)
    exe_sha=hashlib.sha256(exe.read_bytes()).hexdigest()
    if hashlib.sha256(chrome.read_bytes()).hexdigest()!=s.CHROME:raise ValueError("Wrong Chromium pin")
    rows,rejected=exact_extra()
    def two_histories(row):
        official=with_actual_state(exe,row)
        specified=with_actual_state(exe,row,"specified") if len(row["properties"])>1 else official
        return {**official,"native_complete":official["native_complete"] and specified["native_complete"],
                "specified_history_complete":specified["native_complete"],
                "specified_history_case_status":specified["native_case_status"],
                "specified_history_native":specified["native"]}
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool: rows=list(pool.map(two_histories,rows))
    print(len(rows),sum(r["native_complete"] for r in rows),rejected,flush=True)
    candidates=[r for r in rows if r["native_complete"]]
    controls=base.controls()
    for r in controls:
        r["properties"]=[c["property"] for c in r["calls"]]
    controls=[with_actual_state(exe,r) for r in controls]
    s.HELPERS=m.HELPERS;s.expected_name=base.name
    witnessed=s.chromium_run(chrome,candidates,controls)
    for r in controls:
        ref=witnessed[r["id"]]
        if (ref["status"]=="match")!=r["should_match"] or r["native_complete"]!=r["should_match"] or not ref["complete_names"] or not ref["all_requests_expected"] or ref["harness_status"]!=0: raise ValueError("Failed confirmation control")
    for r in rows:r["chromium"]=witnessed.get(r["id"],{"status":"not_attempted_native_incomplete"})
    ids=sorted(r["id"] for r in candidates if r["chromium"]["status"]=="match")
    if hashlib.sha256(exe.read_bytes()).hexdigest()!=exe_sha:raise ValueError("Native executable changed")
    report={"revision":s.REVISION,"native_sha256":exe_sha,"chromium_sha256":s.CHROME,
            "census_sha256":hashlib.sha256(base.ROSTER.read_bytes()).hexdigest(),"population":40514,
            "admitted":len(rows),"verified_complete_fixtures":len(ids),"verified_ids":ids,"refused":rejected,
            "chromium_outcomes":collections.Counter(r["chromium"]["status"] for r in rows),
            "native_case_outcomes":collections.Counter(x for r in rows for x in r["native_case_status"]),
            "results":rows}
    m.write_json(a.output,report)
    print({k:v for k,v in report.items() if k not in {"results","verified_ids"}},flush=True)
if __name__=="__main__":main()
