"""Seal v53's unique original WPT passes and retain narrower observed cohorts."""
import argparse
from collections import Counter
import gzip
from hashlib import sha256
import json
from pathlib import Path

HERE=Path(__file__).resolve().parent

def digest(p):
    return sha256(p.read_bytes()).hexdigest()

def read(path):
    raw=path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix==".gz" else raw)

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for label in ("native","specified","computed","physical-probe","output"):
        parser.add_argument("--"+label, type=Path, required=True)
    a=parser.parse_args()
    prev=read(HERE.parent/"goal-css52/release-css-progress.json")
    standing=set(prev["verified_urls"])
    revision=prev["revision"]; den=prev["denominator"]; chrome=prev["chromium_sha256"]; native=digest(a.native)
    assert len(standing)==prev["verified"]==671 and den==40514
    reports={}
    def report(name):
        p=HERE/name
        reports[name]=digest(p)
        return read(p)
    lanes={}
    for lane,exe,roster,old_count in (("specified",a.specified,124,300),("computed",a.computed,13,138)):
        pair=report(f"paired-{lane}.json.gz")
        retention=report(f"retained-{lane}.json.gz")
        for d in (pair,retention):
            assert d["native_sha256"]==digest(exe) and d["population"]==den and d["wpt_revision"]==revision and d["kind"]==lane
        assert pair["admitted"]==roster and pair["fresh_chromium_sha256"]==chrome
        ids=set(pair["verified_ids"])
        assert ids==set(pair["verified_native_behavior_gains"])
        assert ids=={r["id"] for r in pair["results"] if r["live_complete"] and r["fresh_chromium"]["status"]=="match"}
        assert not ids & standing
        assert retention["admitted"]==len(set(retention["retained_old_ids"]))==old_count
        assert set(retention["retained_old_ids"])<=standing and not retention["lost_prior_ids"]
        lanes[lane]=ids

    def xhtml_wins(d, count):
        assert d["chromium_sha256"]==chrome
        assert d["denominator"]==den and d["revision"]==revision and d["original_mimes"]
        assert d["sample_count"]==len(d["results"])==count
        wins={r["url"] for r in d["results"] if r["disposition"]=="both_match_upstream_relationship"}
        assert wins==set(d["new_verified_ids"])
        assert all(r["native"]["status"]==r["chromium"]["status"]=="pass" for r in d["results"] if r["url"] in wins)
        assert wins.isdisjoint(standing)
        return wins

    if (HERE/"xhtml-css2-final.json.gz").is_file():
        d=report("xhtml-css2-final.json.gz")
        assert d["native_sha256"]==native
        lanes["xhtml_css2"]=xhtml_wins(d,2710)
        xhtml_mode="full current native and Chromium"
    else:
        names=["xhtml-css2-stock.json.gz","xhtml-css2-remainder.json.gz"]
        stock,remaining=(report(n) for n in names)
        retained_xml=report("xhtml-css2-retention.json")
        expanded=(xhtml_wins(stock,2183),xhtml_wins(remaining,527))
        assert expanded[0].isdisjoint(expanded[1])
        decoded_pins=[sha256(gzip.decompress((HERE/n).read_bytes())).hexdigest() for n in names]
        assert set(decoded_pins)==set(retained_xml["earlier_report_shas"])
        assert remaining["carried_report_sha256"]==decoded_pins[0]
        assert retained_xml["candidate_sha256"]==native and retained_xml["chromium_sha256"]==chrome
        assert retained_xml["revision"]==revision and retained_xml["denominator"]==den and not retained_xml["lost_ids"]
        witnesses={r["url"]:r for d in (stock,remaining) for r in d["results"] if r["url"] in expanded[0]|expanded[1]}
        assert set(witnesses)==set(retained_xml["retained_ids"])==expanded[0]|expanded[1]
        assert all(r["native"]["status"]=="pass" and
                   all(witnesses[r["url"]][k]==r[k] for k in ("test_sha256","reference_sha256","operator","test_mime","reference_mime"))
                   for r in retained_xml["results"])
        assert len(stock["results"])+len(remaining["results"])==len({r["url"] for d in (stock,remaining) for r in d["results"]})==2710
        lanes["xhtml_css2"]=set(witnesses)
        xhtml_mode="full earlier exact MIME Chromium paired census with current native replay of every credited pair"
    xhtml_other=report("xhtml-other.json.gz")
    assert xhtml_other["native_sha256"]==native
    lanes["xhtml_other"]=xhtml_wins(xhtml_other,303)
    original=report("static-v52-discoveries.json")
    historic=report("static-v52-discovery-retention.json")
    assert original["native_sha256"]==prev["integrated_renderer_sha256"] and original["chromium_sha256"]==chrome
    assert historic["candidate_sha256"]==native and historic["chromium_sha256"]==chrome
    assert historic["earlier_proof_sha256"]==reports["static-v52-discoveries.json"]
    assert historic["revision"]==revision and historic["denominator"]==den and not historic["lost_ids"]
    older=set(original["new_verified_ids"])
    assert older==set(historic["retained_ids"]) and len(older)==36 and older.isdisjoint(standing)
    lanes["existing_behavior_discovered"]=older

    static=report("static-exact.json")
    assert static["native_sha256"]==native and static["chrome_sha256" if "chrome_sha256" in static else "chromium_sha256"]==chrome
    assert static["revision"]==revision and static["denominator"]==den and static["sealed_pairs"]==4716
    observed={r["url"] for r in static["results"] if r["paired"]=="both_match_upstream_relationship"}
    assert set(static["new_verified_ids"])==observed and observed.isdisjoint(standing)
    assert reports.setdefault("static-preflight.json.gz",digest(HERE/"static-preflight.json.gz"))==static["preflight_gzip_sha256"]
    lanes["static_final"]=observed

    heights=report("height-exact.json")
    assert heights["candidate_sha256"]==native and heights["chromium_sha256"]==chrome and heights["revision"]==revision
    ids=set(heights["gained_ids"]); assert ids==set(heights["gained_behavior_ids"]) and ids.isdisjoint(standing)
    assert len(heights["results"])==340
    lanes["height_constraints"]=ids

    units=report("physical-stock-harness-integrated.json")
    assert units["candidate_sha256"]==digest(a.physical_probe) and units["chromium_sha256"]==chrome and units["revision"]==revision
    assert units["old_native"]["status"]=="unsupported" and units["new_native"]["status"]=="pass" and units["chromium"]["status"]=="match"
    assert units["new_native"]["complete"] and len(units["new_native"]["observations"])==7 and units["verified_ids"]==[units["url"]]
    lanes["physical_units"]=set(units["verified_ids"])

    retained=report("render-retention.json")
    assert retained["native_sha256"]==native and retained["revision"]==revision and retained["chromium_sha256"]==chrome
    assert retained["retained"]==len(retained["results"])==212 and not retained["lost"]
    assert all(r["retained"] and r["url"] in standing for r in retained["results"])
    for name,count in (("height-controls.json",13),("physical-controls-integrated.json",8),("xhtml-controls.json",5)):
        d=report(name)
        assert d.get("native_sha256",d.get("candidate_sha256"))==native and d["chromium_sha256"]==chrome
        rows=d.get("results",d.get("non_score_controls")); assert len(rows)==count
        assert all((p:=r.get("result",r.get("outcome")))["status"]=="pass" and p["different_pixels"]==0 for r in rows)
    new=set().union(*lanes.values())
    assert not standing & new
    all_ids=standing|new
    counts=Counter(i for xs in lanes.values() for i in xs)
    target=2026
    result=dict(revision=revision,chromium_sha256=chrome,integrated_renderer_sha256=native,
                denominator=den,previous=len(standing),verified=len(all_ids),added=len(new),pct=100*len(all_ids)/den,
                interim_target_percent=5,target=target,remaining=target-len(all_ids),longer_term_target=4052,
                earlier_render_retained=212,earlier_cssom_retained=438,xhtml_css2_proof_mode=xhtml_mode,
                added_by_lane={k:sorted(v) for k,v in lanes.items()},
                overlapping_lanes=sorted(i for i,n in counts.items() if n>1),
                verified_urls=sorted(all_ids),proof_sha256=reports)
    a.output.write_text(json.dumps(result,indent=2)+"\n")
    print({k:v for k,v in result.items() if k not in ("verified_urls","added_by_lane","proof_sha256")})
    print({k:len(v) for k,v in lanes.items()})

if __name__=="__main__":main()
