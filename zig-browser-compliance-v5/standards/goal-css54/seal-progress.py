"""Union new complete pinned WPT passes with the previous verified ledger."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path

REVISION = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
BROWSER = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
INVENTORY = "46753f0c92ffbe58c0420f59cb117b947eb6016cf68b966364a7457b49616737"
POPULATION = 40514


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read(path):
    raw = path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix == ".gz" else raw)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for flag in ("baseline", "inventory", "native", "specified-native", "computed-native", "out"):
        p.add_argument("--" + flag, type=Path, required=True)
    p.add_argument("--report", action="append", required=True, help="lane=filename")
    a = p.parse_args()
    before = read(a.baseline)
    old = set(before["verified_urls"])
    assert before["denominator"] == POPULATION and len(old) == before["verified"] == 1114
    assert before["revision"] == REVISION and before["chromium_sha256"] == BROWSER
    assert digest(a.inventory) == INVENTORY
    inv = read(a.inventory)
    assert inv["revision"] == REVISION and sum(inv["counts"]["run_variants"].values()) == POPULATION
    paths = {r["path"]: r for r in inv["files"]}
    native = digest(a.native)
    lanes = {}
    evidence = {}
    retention = {}
    for item in a.report:
        lane, sep, location = item.partition("=")
        assert lane and sep and lane not in evidence
        path = Path(location)
        report = read(path)
        if lane == "grid":
            assert report["authored"]["counts_toward_wpt"] is False
            report = {**report["official"], "native_sha256": report["native_sha256"],
                      "chromium_sha256": report["chromium_sha256"]}
        assert report["revision"] == REVISION and report["chromium_sha256"] == BROWSER
        assert report["denominator"] == POPULATION
        evidence[lane] = {"file": path.name, "sha256": digest(path)}
        if lane.startswith("retained-"):
            assert report.get("candidate_sha256", report.get("native_sha256")) == native
            assert not report.get("lost_ids", report.get("lost"))
            retention[lane] = report["retained"] if "retained" in report else len(report["retained_ids"])
            continue
        assert report.get("inventory_sha256", INVENTORY) == INVENTORY
        ids = set(report["new_verified_ids"])
        assert len(ids) == len(report["new_verified_ids"]) and old.isdisjoint(ids)
        by_id = {row.get("id", row.get("url")): row for row in report["results"]}
        assert ids <= by_id.keys()
        if lane in {"specified", "computed"}:
            checker = a.specified_native if lane == "specified" else a.computed_native
            old_holdings = 398 if lane == "specified" else 144
            assert report["native_sha256"] == digest(checker)
            assert len(set(report["retained_ids"])) == old_holdings and not report["lost_prior_ids"]
            assert set(report["retained_ids"]) <= old
            retention[lane] = old_holdings
            for ident in ids:
                row = by_id[ident]
                assert row["live_complete"] and row["fresh_chromium"]["status"] == "match"
                assert row["fresh_chromium"]["all_requests_expected"] and row["fresh_chromium"]["complete_names"]
                assert row["path"] == ident.removeprefix("/") and paths[row["path"]]["blob"] == row["blob"]
                assert paths[row["path"]]["type"] == "testharness"
        else:
            assert report["native_sha256"] == native and (lane == "grid" or report["original_mimes"])
            for ident in ids:
                row = by_id[ident]
                c = row["chromium"]
                assert row["test"] == ident.removeprefix("/")
                assert row["native"]["status"] == c["status"] == "pass"
                if lane == "grid":
                    # This whole cohort uses the original standalone HTML
                    # routes in the pinned HTML runner, with no XML guessing.
                    assert all(row[side].endswith(".html") for side in ("test", "reference"))
                else:
                    assert c["original_endpoint_mime"]
                assert c.get("requested_only_original_pair") or c.get("requested_only_original_and_pinned_resources")
                if lane == "ahem":
                    assert (c["font_actually_requested"] or
                            row.get("resource_evidence") == "stylesheet_only_face_unused"
                            and c["pinned_stylesheet_response_verified"]
                            and not any(row["native"]["uses_pinned_ahem_outlines"].values()))
                assert paths[row["test"]]["type"] == "reftest"
                for side in ("test", "reference"):
                    assert paths[row[side]]["blob"] == row[side + "_blob"]
        lanes[lane] = sorted(ids)
    assert {k: retention[k] for k in ("retained-render", "retained-xhtml", "retained-discovered",
        "specified", "computed")} == {"retained-render": 212, "retained-xhtml": 299,
        "retained-discovered": 36, "specified": 398, "computed": 144}
    new = set().union(*map(set, lanes.values()))
    count = len(old | new)
    out = dict(revision=REVISION, chromium_sha256=BROWSER, inventory_sha256=INVENTORY,
               integrated_renderer_sha256=native, denominator=POPULATION, previous=len(old),
               verified=count, added=len(new), pct=count * 100 / POPULATION,
               next_target=2026, remaining=max(0, 2026 - count), longer_term_target=4052,
               added_by_lane=lanes, retention_cohorts=retention, verified_urls=sorted(old | new),
               witness_sha256=evidence)
    a.out.write_text(json.dumps(out, indent=2) + "\n")
    print(f"{count}/{POPULATION} ({out['pct']:.6f}%), +{len(new)}, {out['remaining']} short of 5%")
    print({k: len(v) for k, v in lanes.items()})


if __name__ == "__main__":
    main()
