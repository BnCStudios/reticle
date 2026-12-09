#!/usr/bin/env python3
"""Fail closed on missing milestone evidence. Checks structure, not attestation."""
import argparse
import hashlib
import json
import re
from pathlib import Path

KINDS = {"test_run", "build_run", "browser_run", "dependency_run",
         "network_run", "benchmark_run", "chromium_scorecard"}
STATUS = {"planned", "in_progress", "blocked", "verified"}
HASH = re.compile(r"^[0-9a-f]{64}$")
GATE_ID = re.compile(r"^G[0-9]{2}$")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def present(v):
    return isinstance(v, str) and bool(v.strip())


def load_gates(data):
    require(type(data.get("schema")) is int and data["schema"] == 1, "invalid gate schema")
    rows = data["gates"]
    require(isinstance(rows, list) and len(rows) >= 12, "need at least 12 milestone definitions")
    gates = {}
    for g in rows:
        k = g["id"]
        require(isinstance(k, str) and GATE_ID.fullmatch(k) and k not in gates, "invalid/duplicate gate ID")
        require(present(g["title"]) and present(g["acceptance"]), f"{k}: missing acceptance definition")
        require(isinstance(g["checks"], dict) and 2 <= len(g["checks"]) and
                all(present(c) and typ in KINDS for c, typ in g["checks"].items()),
                f"{k}: invalid acceptance checks")
        deps = g["depends_on"]
        require(isinstance(deps, list) and len(deps) == len(set(deps)) and set(deps) <= gates.keys(),
                f"{k}: unknown, repeated, or not-yet-defined prerequisite")
        gates[k] = g
    return gates


def read_artifact(root, reference, suffixes):
    name = reference.get("path")
    digest = reference.get("sha256")
    require(present(name) and isinstance(digest, str) and HASH.fullmatch(digest),
            "artifact needs path and SHA-256")
    rel = Path(name)
    require(not rel.is_absolute() and ".." not in rel.parts and rel.suffix in suffixes,
            "path must be relative and within the allowed evidence types")
    resolved = (root / rel).resolve(strict=True)
    require(resolved.is_relative_to(root.resolve()) and resolved.is_file(),
            "artifact escapes evidence root or is not a regular file")
    raw = resolved.read_bytes()
    require(raw and hashlib.sha256(raw).hexdigest() == digest, f"missing/changed artifact: {name}")
    return raw


def verify_scorecard(card):
    require(card.get("kind") == "actual_browser" and card.get("speed_comparison_eligible") is True
            and card.get("comparison_blockers") == [] and card.get("exact_outcome_mismatches") == [],
            "actual, complete, parity-gated Chromium scorecard required")
    rows = card.get("per_case_and_actor")
    require(isinstance(rows, list) and rows, "scorecard lacks paired rows")
    actors = {}
    for row in rows:
        a, case = row.get("actor"), row.get("case")
        require(present(case) and a in {"human", "agent"} and a not in actors.setdefault(case, set()),
                "scorecard lacks distinct human and agent rows")
        actors[case].add(a)
        for engine in ("zig", "chromium"):
            x = row[engine]
            require(type(x["expected"]) is int and x["expected"] >= 20 and
                    x["expected"] == x["observed"] == x["correct"] and
                    x["missing"] == 0 and x["wrong_target_actions"] == 0,
                    "scorecard is partial or incorrect")
        require(row["zig"]["expected"] == row["chromium"]["expected"], "unpaired scorecard")
    require(all(v == {"human", "agent"} for v in actors.values()), "scorecard lacks both actors")


def verify_check(root, evidence, check, kind, revision):
    raw = read_artifact(root, evidence, {".json"})
    receipt = json.loads(raw)
    require(receipt.get("schema") == 1 and receipt.get("kind") == kind,
            f"{check}: expected {kind} evidence, not documentation or another kind")
    require(receipt.get("source_revision") == revision and present(receipt.get("run_id")) and
            present(receipt.get("runner")) and present(receipt.get("command")) and
            type(receipt.get("exit_code")) is int and receipt["exit_code"] == 0,
            f"{check}: missing successful execution provenance for this source revision")
    require(receipt.get("checks", {}).get(check) == "pass", f"{check}: missing passing assertion")
    read_artifact(root, receipt.get("transcript", {}), {".log", ".jsonl", ".tap", ".xml"})
    collection = receipt.get("collection", {})
    if kind in {"browser_run", "chromium_scorecard"}:
        require(collection.get("surface") == "actual_browser" and present(collection.get("browser_version")),
                f"{check}: Node/fixture-only evidence does not prove a real browser")
    if check.startswith("physical-"):
        require(collection.get("input") == "human_physical",
                f"{check}: programmatically generated input is not human evidence")
    if kind == "network_run":
        require(collection.get("surface") == "controlled_loopback",
                f"{check}: archived fixtures do not prove live loopback transport")
    if kind == "dependency_run":
        required_package = next(p for p in ("burin", "sinebar", "sluice", "caisson") if p in check)
        require(collection.get("package") == required_package and present(collection.get("resolved_pin")) and
                collection.get("actual_package_loaded") is True,
                f"{check}: real pinned dependency proof is required")
    if kind == "chromium_scorecard":
        verify_scorecard(json.loads(read_artifact(root, collection.get("scorecard", {}), {".json"})))


def validate(definitions, progress, root):
    gates = load_gates(definitions)
    require(type(progress.get("schema")) is int and progress["schema"] == 1, "invalid status schema")
    states = progress.get("gates")
    require(isinstance(states, dict) and set(states) <= gates.keys(), "unknown/non-object statuses")
    revision = progress.get("source_revision", "")
    verified = set()
    disposition = []
    for k, g in gates.items():
        entry = states.get(k, {})
        state = entry.get("status", "planned")
        require(state in STATUS, f"{k}: invalid status")
        blocked_by = [d for d in g["depends_on"] if d not in verified]
        if state == "verified":
            require(present(revision) and not blocked_by, f"{k}: unverified prerequisites or missing revision")
            proofs = entry.get("evidence")
            require(isinstance(proofs, dict) and proofs.keys() == g["checks"].keys(),
                    f"{k}: exactly one proof must be supplied for every required check")
            for check, kind in g["checks"].items():
                verify_check(root, proofs[check], check, kind, revision)
            verified.add(k)
        disposition.append({"id": k, "status": state, "unverified_prerequisites": blocked_by})
    return {"source_revision": revision, "defined": len(gates), "verified": len(verified),
            "chromium_comparison_gate_verified": "G14" in verified, "gates": disposition}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--gates", type=Path, default=Path(__file__).with_name("gates.json"))
    p.add_argument("--status", type=Path, default=Path(__file__).with_name("status.json"))
    p.add_argument("--evidence-root", type=Path)
    args = p.parse_args()
    try:
        result = validate(json.loads(args.gates.read_text()), json.loads(args.status.read_text()),
                          args.evidence_root or args.status.parent)
        print(json.dumps(result, indent=2, allow_nan=False))
    except (OSError, ValueError, AttributeError, KeyError, TypeError) as error:
        p.exit(2, f"gate validation failed: {error}\n")


if __name__ == "__main__":
    main()
