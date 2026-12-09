"""Report changes on frozen WPT/Test262 scope without treating skips as passes."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path

LANES = ("html", "css", "js")


def revision(name, report):
    return report["source_revision" if name == "html" else "revision"]


def normalize(name, report):
    cases = {}
    if name == "html":
        collection, identity = report["cases"], "id"
        controls = (report["chromium"], report["files"], report["not_measured"])
    elif name == "css":
        collection, identity = report["results"], "url"
        controls = (report["chromium"], report["shard"], report["viewport"],
                    {key: report["counts"][key] for key in ("tracked_files", "run_variants", "reftest_variants", "selected", "eligible", "exclusions")})
    elif name == "js":
        collection, identity = report["eligible_cases"], "path"
        controls = (report["browser"], report["shard"], report["inventory_sha256"], report["counts"])
    else:
        raise ValueError("Unknown suite")
    for row in collection:
        fixture = row[identity]
        if not isinstance(fixture, str) or not fixture or fixture in cases:
            raise ValueError(f"Bad or repeated case ID in {name}")
        if name == "html":
            key = (row["sha256"], row["scripting"], row["fragment"])
            ref = (row.get("chromium_matches_upstream"), row.get("chromium_upstream_first_difference"))
            if row["status"] == "compared":
                state = "pass" if row["zig_matches_chromium"] is True else "mismatch"
            else:
                state = row["status"]
        elif name == "css":
            key = (row["test"], row["test_blob"], row["reference"], row["reference_blob"], row["operator"])
            ref = row["chromium"]
            state = row["zig"]["status"]
            if state == "pass" and ref["status"] != "pass":
                state = "reference_unscored"
        else:
            key = (row["blob"], row["sha256"], row["expectation"], row["status"])
            ref = (row["chromium"], row["chromium_observed"])
            state = "pass" if row["zig"] == "match" and row["chromium"] == "match" else row["zig"]
        cases[fixture] = (key, ref, state)
    if not cases:
        raise ValueError("Empty result is not a comparable baseline")
    return (report["schema"], revision(name, report), report["scope"], controls), cases


def delta(name, before, after):
    left_meta, left = normalize(name, before)
    right_meta, right = normalize(name, after)
    changes = []
    counts = Counter()

    def change(case, label, old=None, new=None):
        counts[label] += 1
        changes.append({"case":case,"change":label,"before":old,"after":new})

    if left_meta != right_meta:
        # The per-case changes remain useful diagnostics, but not a claim
        # that one engine run definitively beat another on the same workload.
        change(None, "scope_changed")
    for case in sorted(left.keys() | right.keys()):
        if case not in left or case not in right:
            change(case,"membership_changed")
            continue
        lkey, lref, lstate = left[case]
        rkey, rref, rstate = right[case]
        if lkey != rkey:
            change(case,"fixture_changed",lstate,rstate)
        elif lref != rref:
            change(case,"reference_changed",lstate,rstate)
        elif rstate in {"error","not_run","not_run_zig","not_run_chromium"}:
            change(case,"unrun_or_error",lstate,rstate)
        elif lstate != rstate and (lstate.startswith("excluded") or rstate.startswith("excluded")):
            change(case,"exclusion_changed",lstate,rstate)
        elif lstate == "pass" and rstate != "pass":
            change(case,"regressed",lstate,rstate)
        elif lstate != "pass" and rstate == "pass":
            change(case,"recovered",lstate,rstate)
        elif lstate == rstate:
            counts["unchanged"] += 1
        else:
            change(case,"status_shift",lstate,rstate)
    score = lambda rows: sum(r[2] == "pass" for r in rows.values())
    return {"scope":after["scope"],"revision":revision(name, after),
            "before_passes":score(left),"after_passes":score(right),
            "baseline_cases":len(left),"current_cases":len(right),"changes":changes,
            "counts":dict(sorted(counts.items())),
            "gate":"pass" if counts.keys() <= {"unchanged","recovered","status_shift"} else "fail"}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--baseline",type=Path,required=True,
                   help="Directory containing immutable wide_*_report.json files")
    p.add_argument("--current",type=Path,required=True,
                   help="Directory containing html.json, css.json and js.json")
    p.add_argument("--output",type=Path,required=True)
    a = p.parse_args()
    lanes = {}
    for name in LANES:
        path = a.baseline/f"wide_{name}_report.json"
        before = path.read_bytes()
        current = (a.current/f"{name}.json").read_bytes()
        lanes[name] = delta(name,json.loads(before),json.loads(current))
        lanes[name]["baseline_sha256"] = hashlib.sha256(before).hexdigest()
        lanes[name]["current_sha256"] = hashlib.sha256(current).hexdigest()
    ok = all(r["gate"]=="pass" for r in lanes.values())
    report={"schema":1,"status":"no_regressions" if ok else "regression_or_incomparable",
            "scope":"Exact enrolled evidence only; no overall parity percentage.","lanes":lanes}
    a.output.write_text(json.dumps(report,indent=2)+"\n")
    print(json.dumps({n:(l["before_passes"],l["after_passes"],l["counts"]) for n,l in lanes.items()}))
    return int(not ok)

if __name__ == "__main__":
    raise SystemExit(main())
