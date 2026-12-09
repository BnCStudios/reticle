"""Verify the frozen 399-case JS campaign retained all fixtures and references."""
import argparse
import hashlib
import json
from pathlib import Path


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("before", "after", "output"):
        p.add_argument("--" + arg, type=Path, required=True)
    a = p.parse_args()
    baseline, current = (json.loads(path.read_bytes()) for path in (a.before, a.after))
    for key in ("revision", "inventory_sha256", "counts", "browser", "shard"):
        if baseline[key] != current[key]:
            raise ValueError(f"Pinned coverage or reference identity changed: {key}")
    old, new = ([*r["eligible_cases"]] for r in (baseline, current))
    if len(old) != 399 or len(new) != 399 or len({r["path"] for r in old}) != 399:
        raise ValueError("Invalid frozen Test262 denominator")
    gained, lost, gaps = [], [], []
    for prior, row in zip(old, new, strict=True):
        for key in ("path", "blob", "sha256", "expectation", "chromium", "chromium_observed"):
            if prior[key] != row[key]:
                raise ValueError(f"Changed exact fixture/Chromium outcome: {prior['path']} ({key})")
        if prior["zig"] != "match" and row["zig"] == "match":
            gained.append(row["path"])
        if prior["zig"] == "match" and row["zig"] != "match":
            lost.append(row["path"])
        if row["zig"] != "match":
            gaps.append({"id": row["path"], "status": row["zig"], "observation": row["zig_observed"]})
    result = {
        "scope": "Unchanged bounded non-strict Test262 adapter, independent of strict-mode enrollment",
        "before": baseline["engine_counts"],
        "after": current["engine_counts"],
        "evidence_sha256": {key: hashlib.sha256(path.read_bytes()).hexdigest()
                            for key, path in (("baseline", a.before), ("current", a.after))},
        "gained": gained,
        "lost": lost,
        "gaps": gaps,
    }
    a.output.write_text(json.dumps(result, indent=2) + "\n")
    print(f"{len(gained)} gained, {len(lost)} lost, {len(gaps)} still unmatched")
    return int(bool(lost))


if __name__ == "__main__":
    raise SystemExit(main())
