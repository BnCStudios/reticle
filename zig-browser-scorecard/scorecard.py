#!/usr/bin/env python3
"""Score a frozen, paired browser interaction experiment. Python 3 stdlib."""
import argparse
import json
import math
import statistics
from collections import defaultdict

ENGINES = ("zig", "chromium")
ACTORS = ("human", "agent")
KINDS = ("synthetic_demo", "actual_browser")
EVIDENCE_CLASSES = ("offline_fixture", "real_browser_evidence", "standards_compliance")
METRICS = ("wrong_target_actions", "stale_rejections", "retries",
           "observation_count", "observation_bytes")
MIN_COMPARISON_ROUNDS = 20


def require(ok, why):
    if not ok:
        raise ValueError(why)


def canon(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)


def integer(value):
    return type(value) is int and value >= 0


def nonempty(value):
    return isinstance(value, str) and bool(value.strip())


def p95(values):
    return sorted(values)[math.ceil(.95 * len(values)) - 1]


def default_evidence_class(kind):
    return "real_browser_evidence" if kind == "actual_browser" else "offline_fixture"


def summary(rows, expected):
    total = len(rows)
    if total == 0:
        status = "untested"
    elif total < expected:
        status = "partial"
    elif sum(r["correct"] for r in rows) == total:
        status = "verified"
    else:
        status = "failed"
    return {
        "status": status,
        "observed": total, "expected": expected, "missing": expected - total,
        "correct": sum(r["correct"] for r in rows),
        **{name: sum(r[name] for r in rows) for name in METRICS},
        "latency_ms": None if not total else {
            "median": statistics.median(r["latency_ms"] for r in rows),
            "p95_nearest_rank": p95([r["latency_ms"] for r in rows]),
        },
    }


def score(spec, runs):
    require(type(spec.get("schema")) is int and spec["schema"] == 1, "expected schema 1")
    require(spec.get("kind") in KINDS, "unknown experiment kind")
    evidence_class = spec.get("evidence_class", default_evidence_class(spec["kind"]))
    require(evidence_class in EVIDENCE_CLASSES, "unknown evidence_class")
    require(nonempty(spec.get("experiment_id")), "missing experiment ID")
    rounds = spec.get("rounds")
    require(integer(rounds) and 1 <= rounds <= 10000, "rounds must be in 1..10000")
    require(isinstance(spec.get("cases"), list) and bool(spec["cases"]), "no planned cases")
    cases = {}
    for case in spec["cases"]:
        key, fixture = case.get("id"), case.get("fixture_sha256")
        require(nonempty(key) and key not in cases, "blank/duplicate case ID")
        require(isinstance(fixture, str) and len(fixture) == 64 and
                all(c in "0123456789abcdef" for c in fixture), f"invalid fixture hash: {key}")
        require("expected_outcome" in case, f"missing exact outcome: {key}")
        cases[key] = (fixture, canon(case["expected_outcome"]))
    setups = spec.get("setups")
    require(isinstance(setups, dict) and set(setups) == set(ENGINES), "need two engine setups")
    common = ("machine", "protocol", "workload", "sampling")
    for engine in ENGINES:
        setup = setups[engine]
        require(isinstance(setup, dict) and all(nonempty(setup.get(k))
                for k in ("version", *common)), f"incomplete setup: {engine}")
    same_setup = all(setups["zig"][k] == setups["chromium"][k] for k in common)
    groups = defaultdict(list)
    seen = set()
    mismatches = []
    for line, row in enumerate(runs, 1):
        engine, actor, case, trial = (row.get(k) for k in ("engine", "actor", "case", "round"))
        require(row.get("experiment_id") == spec["experiment_id"] and
                row.get("kind") == spec["kind"], f"run {line}: experiment/kind mismatch")
        row_class = row.get("evidence_class", default_evidence_class(row["kind"]))
        require(row_class == evidence_class, f"run {line}: evidence_class mismatch")
        require(engine in ENGINES and actor in ACTORS and case in cases and
                integer(trial) and 1 <= trial <= rounds, f"run {line}: outside frozen roster")
        ident = (engine, actor, case, trial)
        require(ident not in seen, f"run {line}: duplicate paired run")
        seen.add(ident)
        expected_hash, expected_outcome = cases[case]
        require(row.get("fixture_sha256") == expected_hash, f"run {line}: wrong fixture")
        require(row.get("engine_version") == setups[engine]["version"] and
                row.get("setup") == {k: setups[engine][k] for k in common},
                f"run {line}: setup mismatch")
        require("outcome" in row and all(integer(row.get(k)) for k in METRICS),
                f"run {line}: outcome missing or invalid counters")
        ms = row.get("latency_ms")
        require(type(ms) in (int, float) and 0 <= ms <= 86_400_000 and math.isfinite(ms),
                f"run {line}: invalid latency")
        correct = canon(row["outcome"]) == expected_outcome
        groups[(case, actor, engine)].append({**row, "correct": correct})
        if not correct:
            mismatches.append({"engine": engine, "actor": actor, "case": case, "round": trial,
                               "expected": json.loads(expected_outcome), "actual": row["outcome"]})
    breakdown = []
    for case in cases:
        for actor in ACTORS:
            breakdown.append({
                "case": case, "actor": actor,
                **{e: summary(groups[(case, actor, e)], rounds) for e in ENGINES},
            })
    blocked = []
    if spec["kind"] != "actual_browser":
        blocked.append("synthetic_demo_only")
    if evidence_class != "real_browser_evidence" and spec["kind"] == "actual_browser":
        blocked.append(f"evidence_class_{evidence_class}_not_comparable")
    if not same_setup:
        blocked.append("setups_not_equivalent")
    if any(x[e]["missing"] for x in breakdown for e in ENGINES):
        blocked.append("incomplete_paired_coverage")
    if mismatches:
        blocked.append("incorrect_exact_outcomes")
    if any(x[e]["wrong_target_actions"] for x in breakdown for e in ENGINES):
        blocked.append("wrong_target_actions")
    if rounds < MIN_COMPARISON_ROUNDS:
        blocked.append(f"fewer_than_{MIN_COMPARISON_ROUNDS}_rounds")
    if not blocked:
        if any(not x[e]["latency_ms"][stat] for x in breakdown for e in ENGINES
               for stat in ("median", "p95_nearest_rank")):
            blocked.append("zero_latency_summary")
    if not blocked:
        for x in breakdown:
            x["chromium_over_zig_latency_ratio"] = {
                stat: round(x["chromium"]["latency_ms"][stat] / x["zig"]["latency_ms"][stat], 3)
                for stat in ("median", "p95_nearest_rank")
            }
    return {"experiment_id": spec["experiment_id"], "kind": spec["kind"],
            "evidence_class": evidence_class,
            "scope": "Frozen fixtures and actor routes only; no full-browser superiority claim.",
            "speed_comparison_eligible": not blocked, "comparison_blockers": blocked,
            "per_case_and_actor": breakdown, "exact_outcome_mismatches": mismatches}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("spec", type=argparse.FileType("r", encoding="utf-8"))
    parser.add_argument("runs", type=argparse.FileType("r", encoding="utf-8"))
    args = parser.parse_args()
    try:
        result = score(json.load(args.spec), (json.loads(line) for line in args.runs if line.strip()))
        print(json.dumps(result, indent=2, allow_nan=False))
    except (KeyError, AttributeError, TypeError, ValueError) as error:
        parser.exit(2, f"invalid experiment: {error}\n")


if __name__ == "__main__":
    main()
