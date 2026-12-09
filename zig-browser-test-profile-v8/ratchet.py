"""Per-fixture regression gate for scoped browser comparisons."""
from hashlib import sha256
from collections import Counter
import json


def identity(*fields):
    return sha256(json.dumps(fields, ensure_ascii=False, separators=(",", ":")).encode()).hexdigest()


def observations(lane, report):
    result = {}
    for row in report["cases"]:
        key = row["id"]
        if not isinstance(key, str) or not key or key in result:
            raise ValueError(f"{lane}: invalid or duplicate fixture ID: {key!r}")
        if lane == "wpt_tree":
            digest = identity(report["source_revision"], row["sha256"])
            if row["status"] == "out_of_scope":
                status = "excluded"
            elif row["status"] != "compared":
                status = "not_run"
            elif row["chromium_matches_upstream"] is not True:
                status = "reference_disagreement"
            elif row["zig_matches_upstream"] is True and row["zig_matches_chromium"] is True:
                status = "pass"
            else:
                status = "fail"
        elif lane == "html_holdout":
            digest = identity(row["source"])
            status = row["native"]["candidate"]["status"]
        elif lane == "css_geometry":
            digest = identity(row["native_source"], row["chromium_source"], row["viewport"])
            status = row["status"]
        else:
            raise ValueError(f"Unknown ratchet lane: {lane}")
        if status not in {"pass", "fail", "excluded", "not_run", "reference_disagreement"}:
            raise ValueError(f"{lane}: invalid result {status!r}")
        result[key] = {"fingerprint": digest, "status": status}
    if not result:
        raise ValueError(f"{lane}: empty fixture inventory")
    return result


def compare(locked, observed):
    # A growing pass count cannot hide a regression or a deleted fixture.
    counts = Counter()
    changes = []
    baseline_values = {"pass", "fail", "excluded"}
    if not locked or any(r["status"] not in baseline_values for r in locked.values()):
        raise ValueError("Invalid locked baseline")
    for key in sorted(locked.keys() | observed.keys()):
        old, new = locked.get(key), observed.get(key)
        if old is None or new is None:
            kind = "inventory_changed"
        elif old["fingerprint"] != new["fingerprint"]:
            kind = "fixture_changed"
        else:
            before, after = old["status"], new["status"]
            if after in {"not_run", "reference_disagreement"}:
                kind = after
            elif before == after:
                kind = "known_gap" if after == "fail" else after
            elif before == "fail" and after == "pass":
                kind = "improved"
            else:
                kind = "regressed"
        counts[kind] += 1
        if kind not in {"known_gap", "excluded", "pass"}:
            changes.append({"id": key, "result": kind,
                            "previous": old and old["status"], "actual": new and new["status"]})
    nonregression = {"pass", "improved", "known_gap", "excluded"}
    return {
        "status": ("mismatch" if not counts.keys() <= nonregression
                   else "incomplete" if counts["known_gap"] else "pass"),
        "counts": dict(sorted(counts.items())),
        "changes": changes,
    }
