"""Compare sealed default-mode CSS outcomes; keep reference expansion distinct from engine fixes."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path

PASS = "both_match_upstream_relationship"

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for opt in ("previous", "current", "new-shard", "output"):
        p.add_argument("--"+opt, type=Path, required=True)
    a = p.parse_args()
    def read(f):
        raw = f.read_bytes()
        return json.loads(raw), sha256(raw).hexdigest()
    before, bh = read(a.previous)
    after, ah = read(a.current)
    shard, sh = read(a.new_shard)
    assert before["wpt_revision"] == after["wpt_revision"] == shard["revision"]
    assert before["inventory_sha256"] == after["inventory_sha256"] == shard["inventory_sha256"]
    assert shard["native_sha256"] == after["zig_sha256"]
    assert shard["chromium"]["sha256"] == after["chromium_sha256"] == before["chromium_sha256"]
    prior = {r["url"]:r for r in before["results"]}
    current = {r["url"]:r for r in after["results"]}
    assert len(prior) == len(before["results"]) == len(current) == len(after["results"]) == 4716
    assert set(prior) == set(current)
    extra = {r["url"]:r for r in shard["results"]}
    assert len(extra) == len(shard["results"]) == shard["counts"]["selected"]
    for key, row in current.items():
        old = prior[key]
        assert row["chromium"] == old["chromium"]
        assert row["zig"]["status"] == old["zig"]["status"], (key, row, old)
        assert row["paired"] == old["paired"], (key, row, old)
    for key, row in extra.items():
        assert prior[key]["chromium"]["status"] == "not_run"
        assert row["zig"] == current[key]["zig"], (key, row, current[key])
        assert row["zig"]["status"] == prior[key]["zig"]["status"]
        for field in ("test","reference","operator","test_blob","reference_blob"):
            assert row[field] == current[key][field]
    kept = sum(row["paired"] == PASS for row in current.values())
    newly_paired = sum(row["paired"] == PASS for row in extra.values())
    report = dict(scope="Default profile, comparison to prior same-case outcomes; new reference is coverage expansion, not an engine fix.",
                  original_case_count=len(current), retained_paired=kept,
                  native_dispositions=dict(Counter(r["zig"]["status"] for r in current.values())),
                  added_reference_cases=len(extra), newly_paired=newly_paired,
                  reference_scored_cases=after["summary"]["with_archived_reference"]+len(extra),
                  without_reference=after["summary"]["without_reference"]-len(extra),
                  paired_total=kept+newly_paired,
                  previous_report_sha256=bh, current_report_sha256=ah, added_shard_sha256=sh)
    a.output.write_text(json.dumps(report,indent=2)+"\n")
    print(json.dumps(report))

if __name__=="__main__":
    main()
