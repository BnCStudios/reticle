"""Fixed-denominator verified pass rates for exact sealed native engine runs.

The eligible roster is deliberately distinct from the full pinned inventory.
Conformance claims from differently pinned or overlapping projections are not
added. A pinned case may stay outside a runner without being called a failure.
"""
import argparse
from hashlib import sha256
from pathlib import Path
import json

ROOT = Path(__file__).resolve().parents[3]
CENSUS = ROOT/"zig-browser-compliance-v5/standards/visual-v34/full-suite-census.json"
PAIR = "both_match_upstream_relationship"

def load(path):
    raw = path.read_bytes()
    return json.loads(raw),sha256(raw).hexdigest()

def row(name, numerator, attempted, total, evidence, prior, unscored):
    assert 0 <= numerator <= attempted <= total and 0 <= prior <= total
    return dict(name=name,verified_passes=numerator,attempted=attempted,total=total,
                pass_pct_of_full=round(100*numerator/total,6),
                pass_pct_of_attempted=round(100*numerator/attempted,6),
                previous_verified_passes=prior,
                percentage_point_delta=round(100*(numerator-prior)/total,6),
                outside_this_runner=total-attempted,attempted_but_not_verified=attempted-numerator,
                evidence_sha256=evidence,dispositions=unscored)

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("css","prior-css","js","prior-js","html","prior-html","output"):
        p.add_argument("--"+key,type=Path,required=True)
    p.add_argument("--doctype",type=Path)
    a = p.parse_args()
    census,cs = load(CENSUS)
    directory = census["wpt"]["manifest_by_directory"]
    wp = census["pins"]["wpt"]; jp = census["pins"]["test262"]
    css,css_sha = load(a.css); prior_css,_ = load(a.prior_css)
    assert css["wpt_revision"] == prior_css["wpt_revision"] == wp
    assert css["inventory_sha256"] == prior_css["inventory_sha256"]
    for r in (css,prior_css):
        assert len({x["url"] for x in r["results"]}) == len(r["results"]) == r["summary"]["executed_native"] == 4716
    def pairs(d):
        return sum(x["paired"] == PAIR for x in d["results"])
    js,js_sha = load(a.js); prior_js,_ = load(a.prior_js)
    assert js["revision"] == prior_js["revision"] == jp
    for r in (js,prior_js):
        assert r["counts"]["eligible"] + r["counts"]["outside_adapter"] == census["test262"]["standalone"]
        assert r["counts"]["eligible"] == 399 == len(r["eligible_cases"])
    h,h_sha = load(a.html); prior_h,_ = load(a.prior_html)
    for r in (h,prior_h):
        assert r["source_revision"] == wp and r["counts"]["upstream_records_in_verified_files"] == census["html_parser"]["records"]
        assert len({x["id"] for x in r["cases"]}) == len(r["cases"]) == census["html_parser"]["records"]
    def tree_pass(d):
        return sum(x["status"] == "compared" and x["zig_matches_chromium"] and x["zig_matches_upstream"]
                   and x["chromium_matches_upstream"] for x in d["cases"])
    scores = [
        row("CSS WPT variants",pairs(css),len(css["results"]),directory["css"]["test_variants"],css_sha,pairs(prior_css),
            css["summary"]["zig"]),
        row("Standalone Test262 JavaScript files",js["paired_matches"],js["counts"]["eligible"],
            census["test262"]["standalone"],js_sha,prior_js["paired_matches"],js["engine_counts"]),
        row("HTML parser cases: primary document-tree projection",
            tree_pass(h),h["counts"]["eligible"],census["html_parser"]["records"],h_sha,tree_pass(prior_h),
            h["counts"]["totals_by_disposition"]),
    ]
    result = dict(scope="Verified lower bounds for specific runners; no browser-wide compliance claim or combined percentage.",
        pins=census["pins"],census_sha256=cs,rows=scores,unscored_context={
            "full_wpt_variants":directory["(all WPT)"]["test_variants"],
            "wpt_html_variants":directory["html"]["test_variants"],
            "wpt_dom_variants":directory["dom"]["test_variants"],
            "vendored_test262_variants":directory["(all WPT)"]["by_kind"]["test262"]["variants"],
            "why":"Parser .dat cases have a different unit from WPT html/ manifest IDs. Vendored Test262 overlaps a separately pinned standalone suite and cannot be pooled."
        })
    if a.doctype:
        d, dsha = load(a.doctype)
        assert d["revision"] == wp
        pinned = {r["id"]:r["sha256"] for r in h["cases"]}
        enrolled = [r for r in d["results"] if r["lane"] in ("family","broad") and r["status"] == "compared"]
        assert len({r["id"] for r in enrolled}) == len(enrolled)
        assert all(pinned[r["id"]] == r["source_sha256"] for r in enrolled)
        good = sum(r["native_matches_chromium_doctype"] and r["native_matches_upstream_doctype"] and
                   r["native_matches_chromium_compat"] for r in enrolled)
        total = d["counts"]["identified_pinned_records"]
        result["new_doctype_projection"] = {
            "verified_passes":good, "attempted":len(enrolled), "full_detected_doctype_family":total,
            "pass_pct_of_full_detected_family":round(100*good/total,6),
            "pass_pct_of_attempted":round(100*good/len(enrolled),6),
            "evidence_sha256":dsha,
            "scope":"Document type metadata and compat mode; can overlap the primary document-tree row.",
        }
    a.output.write_text(json.dumps(result,indent=2)+"\n")
    for r in scores:
        print(f'{r["name"]}: {r["verified_passes"]}/{r["total"]} ({r["pass_pct_of_full"]:.2f}% full), '
              f'{r["verified_passes"]}/{r["attempted"]} ({r["pass_pct_of_attempted"]:.2f}% tested)')

if __name__ == "__main__":
    main()
