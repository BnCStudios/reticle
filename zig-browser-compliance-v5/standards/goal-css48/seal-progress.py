"""Seal distinct verified render, specified, computed, and color WPT variants."""
import argparse
import importlib.util
import json
from hashlib import sha256
from pathlib import Path

HERE = Path(__file__).resolve().parent
PREV = HERE.parent / "goal-css47"

def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m

def read(p):
    return json.loads(p.read_bytes())

def digest(p):
    return sha256(p.read_bytes()).hexdigest()

def validated_lane(payload, roster, keep, ref_key, obs_key, assess, name):
    actual = {r["id"]: r for r in payload["results"]}
    assert len(actual) == len(payload["results"])
    assert set(keep) <= actual.keys() and len(keep) == len(set(keep))
    for key in keep:
        row, original = actual[key], roster[key]
        assert all(row[k] == original[k] for k in ("id", "path", "blob", "sha256", "helpers", "calls", "context"))
        ref = row[ref_key]
        assert row["native_complete"] and ref["status"] == "match" and ref["harness_status"] == 0
        assert ref["complete_names"] and ref["all_requests_expected"]
        calls = row["calls"]
        assert len(calls) and len(calls) == len(ref["tests"]) == len(row[obs_key])
        assert [t["name"] for t in ref["tests"]] == [name(c) for c in calls]
        assert all(t["status"] == 0 for t in ref["tests"])
        assert all(assess(c, o) == "pass" for c, o in zip(calls, row[obs_key], strict=True))
    return set(keep)

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("specified-sealed", "computed", "computed-native", "color", "color-native", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    o = p.parse_args()
    comp = module("checkpoint_computed", PREV / "computed-exact.py")
    previous = read(PREV / "css-progress-v47-successor.json")
    specified = read(o.specified_sealed)
    computed = read(o.computed)
    color = read(o.color)
    for d, revision_field, total_field in (
        (specified, "wpt_revision", "test_inventory"),
        (computed, "revision", "global_css_variants"),
        (color, "revision", "denominator"),
    ):
        assert d[revision_field] == comp.s.REVISION and d[total_field] == 40514
        assert d["chromium_sha256"] == comp.s.CHROME
    assert computed["native_sha256"] == digest(o.computed_native)
    assert color["native_sha256"] == digest(o.color_native)
    assert computed["native_control_guard"] and computed["chromium_control_guard"]
    comp_roster = {r["id"]: r for r in comp.prepare(True, True)[0]}
    comp_ids = validated_lane(computed, comp_roster, computed["verified_ids"], "fresh_chromium", "native", comp.assess, comp.name)
    import sys
    sys.path.insert(0, str(comp.s.SOURCE / "tools"))
    import localpaths  # noqa: F401; installs pinned WPT import paths
    color_lane = module("checkpoint_color", HERE / "color-cssom-context-replay.py")
    color_roster = {r["id"]: r for r in color_lane.candidates()[0]}
    color_ids = validated_lane(color, color_roster, color["verified_urls"], "chromium", "observations", color_lane.assess, color_lane.expected_name)
    specified_and_render = set(specified["verified_urls"])
    prior = set(previous["verified_urls"])
    assert len(prior) == previous["verified"] == 428
    assert prior <= specified_and_render, sorted(prior - specified_and_render)
    lanes = {
        "rendered": 191,
        "specified": specified["cssom_tests_verified"],
        "computed_extra": len(comp_ids - specified_and_render),
        "color_extra": len(color_ids - (specified_and_render | comp_ids)),
    }
    verified = specified_and_render | comp_ids | color_ids
    assert sum(lanes.values()) == len(verified)
    sealed = dict(revision=comp.s.REVISION, chromium_sha256=comp.s.CHROME, denominator=40514,
                  previous=len(prior), added=len(verified-prior), verified=len(verified),
                  pct=100*len(verified)/40514, target=4052, remaining=4052-len(verified),
                  lanes=lanes, verified_urls=sorted(verified),
                  report_sha256={n: digest(f) for n, f in (
                      ("specified_and_render", o.specified_sealed), ("computed", o.computed), ("color", o.color))})
    o.output.write_text(json.dumps(sealed, indent=2) + "\n")
    print({k: v for k, v in sealed.items() if k != "verified_urls"})

if __name__ == "__main__":
    main()
