"""Recompute distinct pinned HTML parser IDs observed across audited lanes."""
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import sys


ROOT = Path(__file__).resolve().parents[3]
STD = "zig-browser-compliance-v5/standards"
TESTS = "zig-browser-html-oracle-v6/tests"
REPORTS = (
    ("document", f"{STD}/wide_html_report_v23.json", "cases", 1109),
    ("fragment", f"{STD}/html-fragments-v19.json", "results", 174),
    ("selectedcontent", f"{TESTS}/selectedcontent-v33.json", "results", 4),
    ("input", f"{TESTS}/input-mode-v34.json", "results", 19),
    ("template", f"{TESTS}/template-contents-v35.json", "results", 110),
    ("comment", f"{TESTS}/comment-wpt-v36.json", "results", 101),
    ("processing_instruction", f"{TESTS}/instruction-wpt-v37.json", "results", 130),
)
PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"


def data(path):
    blob = (ROOT / path).read_bytes()
    contents = json.loads(blob)
    if contents.get("revision", contents.get("source_revision")) != PIN:
        raise ValueError(f"Unexpected fixture pin in {path}")
    return contents, sha256(blob).hexdigest()


def observed(row, lane):
    if lane in {"document", "fragment"}:
        return row["status"] == "compared"
    return "git_blob" in row and row.get("status", "compared") == "compared"


def main():
    document, _ = data(REPORTS[0][1])
    records = {r["id"]: r for r in document["cases"]}
    if len(records) != len(document["cases"]) or len(records) != 1973:
        raise ValueError("Pinned parser fixture inventory differs or contains duplicates")
    verified_files = document["counts"]["pinned_files_with_verified_inventory"]
    if verified_files != len(document["files"]) or verified_files != 62:
        raise ValueError("Pinned fixture blob verification differs")
    union, output = set(), []
    for lane, path, field, expected_count in REPORTS:
        report, digest = data(path)
        ids = set()
        for row in report[field]:
            if not observed(row, lane):
                continue
            case_id = row["id"]
            if case_id in ids:
                raise ValueError(f"Duplicate observed ID in {lane}: {case_id}")
            if case_id not in records or records[case_id]["sha256"] != row.get("source_sha256", row.get("sha256")):
                raise ValueError(f"ID/digest missing from pinned source inventory: {lane} / {case_id}")
            ids.add(case_id)
        if len(ids) != expected_count:
            raise ValueError(f"Observation count for {lane} is {len(ids)}, expected {expected_count}")
        new = sorted(ids - union)
        union.update(ids)
        output.append({"lane": lane, "report": path, "report_sha256": digest, "observed": len(ids),
                       "new_unique": len(new), "already_observed": len(ids) - len(new),
                       "cumulative_unique": len(union),
                       **({"new_ids": new} if lane in {"comment", "processing_instruction"} else {})})
    if output[-2]["cumulative_unique"] != 1419:
        raise ValueError("Prior report set does not reproduce the v36 denominator")
    print(json.dumps({"schema": 1, "fixture_revision": PIN, "verified_dat_files": verified_files,
                      "inventory_records": len(records), "prior_v36_unique": output[-2]["cumulative_unique"],
                      "v37_unique": len(union), "not_yet_observed": len(records) - len(union),
                      "observed_by_input_kind": dict(sorted(Counter(
                          "fragment" if records[case_id]["fragment"] else "document" for case_id in union).items())),
                      "scope": "At least one observation by one of the seven pinned report lanes, not all-node compliance or a pass count. Released v36's set excludes the separate older noscript-only replay.",
                      "lanes": output}, indent=2))


if __name__ == "__main__":
    sys.exit(main())
