"""Pinned WPT HTML/CSS/DOM compatibility ledger verifier, diff gate, and Markdown reporter.

Enforces strict separation across parser_subset, offline_fixture, real_browser_evidence,
and standards_compliance, exact exercised/denominator/mismatch/skip conservation against
visual-v34/full-suite-census.json, no hidden fallback to a reference browser, non-poolable
slice accounting for newly merged Zig slices, and regression detection against a baseline ledger.
"""
from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import sys
from typing import Any

ALLOWED_EVIDENCE_CLASSES = frozenset({
    "parser_subset",
    "offline_fixture",
    "real_browser_evidence",
    "standards_compliance",
})
FORBIDDEN_POOLING_KEYS = frozenset({
    "combined_score",
    "combined_pass_rate",
    "pooled_pass_rate",
    "overall_compliance_pct",
    "browser_compliance_pct",
})
REQUIRED_WPT_LANES = {
    "wpt_css_sealed_default": ("css", "real_browser_evidence", "wpt_manifest_variant"),
    "wpt_html": ("html", "real_browser_evidence", "wpt_manifest_variant"),
    "wpt_dom": ("dom", "real_browser_evidence", "wpt_manifest_variant"),
    "html_parser_dat": (None, "parser_subset", "html5lib_dat_record"),
    "test262_standalone": (None, "real_browser_evidence", "test262_source_file"),
}
ALLOWED_UNSUPPORTED_STATUSES = frozenset({"unsupported", "skipped", "not_run"})
HEX40_RE = re.compile(r"^[0-9a-f]{40}$")

STANDARDS_DIR = Path(__file__).resolve().parent
REPO_ROOT = STANDARDS_DIR.parents[1]
DEFAULT_LEDGER = STANDARDS_DIR / "wpt_compat_ledger.json"
DEFAULT_CENSUS = STANDARDS_DIR / "visual-v34" / "full-suite-census.json"
DEFAULT_MARKDOWN = STANDARDS_DIR / "WPT_COMPATIBILITY_LEDGER.md"


class LedgerError(ValueError):
    """Raised when a compatibility ledger violates schema, pin, accounting, or regression rules."""


def load_json_with_sha256(path: Path) -> tuple[dict[str, Any], str]:
    raw = path.read_bytes()
    return json.loads(raw), sha256(raw).hexdigest()


def _require_non_neg_int(obj: dict[str, Any], key: str, ctx: str) -> int:
    val = obj.get(key)
    if not isinstance(val, int) or isinstance(val, bool) or val < 0:
        raise LedgerError(f"{ctx}: '{key}' must be a non-negative integer, got {val!r}")
    return val


def _require_hex40(val: Any, ctx: str) -> str:
    if not isinstance(val, str) or not HEX40_RE.match(val):
        raise LedgerError(f"{ctx}: expected 40-char lowercase hex commit SHA, got {val!r}")
    return val


def validate_ledger(
    ledger: dict[str, Any],
    census: dict[str, Any],
    census_sha256: str,
) -> dict[str, Any]:
    """Validate schema, pins, census denominators, conservation, separation, slices, and gap docs."""
    if not isinstance(ledger, dict):
        raise LedgerError("Ledger root must be a JSON object")

    for forbidden in FORBIDDEN_POOLING_KEYS:
        if forbidden in ledger:
            raise LedgerError(f"Forbidden cross-suite pooling key present: {forbidden}")

    if ledger.get("schema") != 1:
        raise LedgerError(f"Unsupported schema version: {ledger.get('schema')!r}")

    if ledger.get("standards_compliance_claimed") is not False:
        raise LedgerError("standards_compliance_claimed must be false unless full-inventory compliance is verified")

    pins = ledger.get("pins")
    if not isinstance(pins, dict):
        raise LedgerError("Missing 'pins' object")

    census_pins = census["pins"]
    if pins.get("wpt_revision") != census_pins["wpt"]:
        raise LedgerError(
            f"WPT revision mismatch: ledger={pins.get('wpt_revision')!r} census={census_pins['wpt']!r}"
        )
    if pins.get("wpt_manifest_sha256") != census_pins["wpt_manifest_sha256"]:
        raise LedgerError("WPT manifest SHA-256 mismatch against pinned census")
    if pins.get("wpt_manifest_version") != census_pins["wpt_manifest_version"]:
        raise LedgerError("WPT manifest version mismatch against pinned census")
    if pins.get("test262_revision") != census_pins["test262"]:
        raise LedgerError("Test262 revision mismatch against pinned census")
    if pins.get("census_sha256") != census_sha256:
        raise LedgerError(
            f"Census SHA-256 mismatch: ledger={pins.get('census_sha256')!r} actual={census_sha256!r}"
        )

    evidence_classes = ledger.get("evidence_classes")
    if not isinstance(evidence_classes, dict) or set(evidence_classes.keys()) != ALLOWED_EVIDENCE_CLASSES:
        raise LedgerError("evidence_classes must declare all four distinct classes")

    lanes = ledger.get("lanes")
    if not isinstance(lanes, list) or not lanes:
        raise LedgerError("'lanes' must be a non-empty list")

    manifest_dirs = census["wpt"]["manifest_by_directory"]
    lanes_by_id: dict[str, dict[str, Any]] = {}

    for lane in lanes:
        if not isinstance(lane, dict):
            raise LedgerError("Each lane must be a JSON object")
        lane_id = lane.get("id")
        if not isinstance(lane_id, str) or not lane_id:
            raise LedgerError("Lane missing non-empty string 'id'")
        if lane_id in lanes_by_id:
            raise LedgerError(f"Duplicate lane id: {lane_id}")
        lanes_by_id[lane_id] = lane

        ev_class = lane.get("evidence_class")
        if ev_class not in ALLOWED_EVIDENCE_CLASSES:
            raise LedgerError(f"{lane_id}: invalid evidence_class {ev_class!r}")
        if ev_class == "standards_compliance":
            raise LedgerError(f"{lane_id}: cannot claim standards_compliance without full-inventory proof")

        if lane.get("allows_pooling") is not False:
            raise LedgerError(f"{lane_id}: allows_pooling must be false")
        if lane.get("fallback_to_reference_browser") is not False:
            raise LedgerError(f"{lane_id}: fallback_to_reference_browser must be false (G13 no-hidden-fallback)")

        if "commit_sha" in lane and lane["commit_sha"] is not None:
            _require_hex40(lane["commit_sha"], f"{lane_id}.commit_sha")

        denom = _require_non_neg_int(lane, "denominator", lane_id)
        exercised = _require_non_neg_int(lane, "exercised", lane_id)
        passed = _require_non_neg_int(lane, "passed", lane_id)
        mismatches = _require_non_neg_int(lane, "mismatches", lane_id)
        inconclusive = _require_non_neg_int(lane, "inconclusive", lane_id)
        unsupported = _require_non_neg_int(lane, "unsupported", lane_id)
        skipped = _require_non_neg_int(lane, "skipped", lane_id)
        not_run = _require_non_neg_int(lane, "not_run", lane_id)

        if denom == 0:
            raise LedgerError(f"{lane_id}: denominator must be > 0")
        if passed + mismatches + inconclusive + unsupported != exercised:
            raise LedgerError(
                f"{lane_id}: exercised ({exercised}) != passed ({passed}) + mismatches ({mismatches}) "
                f"+ inconclusive ({inconclusive}) + unsupported ({unsupported})"
            )
        if exercised + skipped + not_run != denom:
            raise LedgerError(
                f"{lane_id}: exercised ({exercised}) + skipped ({skipped}) + not_run ({not_run}) != denominator ({denom})"
            )

        if "skip_breakdown" in lane:
            sb = lane["skip_breakdown"]
            if not isinstance(sb, dict) or not sb:
                raise LedgerError(f"{lane_id}: skip_breakdown must be a non-empty object")
            sb_sum = sum(_require_non_neg_int(sb, k, f"{lane_id}.skip_breakdown") for k in sb)
            if sb_sum != skipped:
                raise LedgerError(f"{lane_id}: skip_breakdown sum ({sb_sum}) != skipped ({skipped})")

        census_dir = lane.get("census_directory")
        if census_dir is not None:
            if census_dir not in manifest_dirs:
                raise LedgerError(f"{lane_id}: unknown census_directory {census_dir!r}")
            expected_denom = manifest_dirs[census_dir]["test_variants"]
            if denom != expected_denom:
                raise LedgerError(
                    f"{lane_id}: denominator ({denom}) != pinned census {census_dir}/ test_variants ({expected_denom})"
                )
            if "runner_breakdown" in lane:
                rb = lane["runner_breakdown"]
                if not isinstance(rb, dict):
                    raise LedgerError(f"{lane_id}: runner_breakdown must be an object")
                rb_sum = sum(_require_non_neg_int(rb, k, f"{lane_id}.runner_breakdown") for k in rb)
                if rb_sum != denom:
                    raise LedgerError(f"{lane_id}: runner_breakdown sum ({rb_sum}) != denominator ({denom})")
                census_kinds = manifest_dirs[census_dir]["by_kind"]
                for kind, count in rb.items():
                    if kind not in census_kinds or census_kinds[kind]["variants"] != count:
                        raise LedgerError(
                            f"{lane_id}: runner_breakdown[{kind!r}]={count} disagrees with pinned census"
                        )

    for req_id, (req_dir, req_class, req_unit) in REQUIRED_WPT_LANES.items():
        if req_id not in lanes_by_id:
            raise LedgerError(f"Missing required lane: {req_id}")
        lane = lanes_by_id[req_id]
        if lane.get("census_directory") != req_dir:
            raise LedgerError(f"{req_id}: expected census_directory={req_dir!r}")
        if lane.get("evidence_class") != req_class:
            raise LedgerError(f"{req_id}: expected evidence_class={req_class!r}, got {lane.get('evidence_class')!r}")
        if lane.get("unit") != req_unit:
            raise LedgerError(f"{req_id}: expected unit={req_unit!r}, got {lane.get('unit')!r}")

    if lanes_by_id["html_parser_dat"]["denominator"] != census["html_parser"]["records"]:
        raise LedgerError("html_parser_dat denominator disagrees with pinned census html_parser.records")
    if lanes_by_id["test262_standalone"]["denominator"] != census["test262"]["standalone"]:
        raise LedgerError("test262_standalone denominator disagrees with pinned census test262.standalone")

    overlaps = ledger.get("non_poolable_overlaps")
    if not isinstance(overlaps, list) or len(overlaps) < 2:
        raise LedgerError("non_poolable_overlaps must explicitly guard parser/WPT and vendored/standalone Test262 overlaps")
    overlap_pairs = {(o.get("primary_lane"), o.get("overlapping_lane")) for o in overlaps if isinstance(o, dict)}
    if ("wpt_html", "html_parser_dat") not in overlap_pairs:
        raise LedgerError("non_poolable_overlaps must guard (wpt_html, html_parser_dat)")
    if ("test262_standalone", "wpt_vendored_test262") not in overlap_pairs:
        raise LedgerError("non_poolable_overlaps must guard (test262_standalone, wpt_vendored_test262)")

    merged_slices_count = 0
    if "merged_zig_slices" in ledger:
        ms = ledger["merged_zig_slices"]
        if not isinstance(ms, dict):
            raise LedgerError("merged_zig_slices must be a JSON object")
        _require_hex40(ms.get("base_sha"), "merged_zig_slices.base_sha")
        _require_hex40(ms.get("head_sha"), "merged_zig_slices.head_sha")
        slices = ms.get("slices")
        if not isinstance(slices, list) or not slices:
            raise LedgerError("merged_zig_slices.slices must be a non-empty list")
        seen_slice_ids: set[str] = set()
        seen_slice_lanes: set[str] = set()
        for sl in slices:
            if not isinstance(sl, dict):
                raise LedgerError("Each merged_zig_slices entry must be a JSON object")
            sl_id = sl.get("id")
            if not isinstance(sl_id, str) or not sl_id or sl_id in seen_slice_ids:
                raise LedgerError(f"Invalid or duplicate merged slice id: {sl_id!r}")
            seen_slice_ids.add(sl_id)

            sl_lane_id = sl.get("lane_id")
            if not isinstance(sl_lane_id, str) or sl_lane_id not in lanes_by_id:
                raise LedgerError(f"{sl_id}: unknown lane_id {sl_lane_id!r}")
            if sl_lane_id in seen_slice_lanes:
                raise LedgerError(f"{sl_id}: duplicate slice mapping for lane {sl_lane_id!r}")
            seen_slice_lanes.add(sl_lane_id)

            sl_lane = lanes_by_id[sl_lane_id]
            if sl_lane["evidence_class"] != "offline_fixture":
                raise LedgerError(
                    f"{sl_id}: merged Zig slice lane {sl_lane_id!r} must have evidence_class='offline_fixture', "
                    f"got {sl_lane['evidence_class']!r}"
                )

            if sl.get("wpt_credit_claimed") is not False:
                raise LedgerError(f"{sl_id}: wpt_credit_claimed must be false for offline_fixture slices")

            commits = sl.get("commits")
            if not isinstance(commits, list) or not commits:
                raise LedgerError(f"{sl_id}: commits must be a non-empty list")
            for idx, sha in enumerate(commits):
                _require_hex40(sha, f"{sl_id}.commits[{idx}]")

            components = sl.get("components")
            if not isinstance(components, list) or not components or not all(
                isinstance(c, str) and c.strip() for c in components
            ):
                raise LedgerError(f"{sl_id}: components must be a non-empty list of strings")

            non_poolable_with = sl.get("non_poolable_with")
            if not isinstance(non_poolable_with, str) or non_poolable_with not in lanes_by_id:
                raise LedgerError(f"{sl_id}: unknown non_poolable_with lane {non_poolable_with!r}")
            if lanes_by_id[non_poolable_with]["evidence_class"] != "real_browser_evidence":
                raise LedgerError(
                    f"{sl_id}: non_poolable_with lane {non_poolable_with!r} must be real_browser_evidence"
                )
            if (non_poolable_with, sl_lane_id) not in overlap_pairs:
                raise LedgerError(
                    f"{sl_id}: non_poolable_overlaps must guard ({non_poolable_with}, {sl_lane_id})"
                )

            if not isinstance(sl.get("summary"), str) or not sl["summary"].strip():
                raise LedgerError(f"{sl_id}: missing summary")
        merged_slices_count = len(slices)

    unsupported_features = ledger.get("unsupported_features")
    if not isinstance(unsupported_features, list) or not unsupported_features:
        raise LedgerError("unsupported_features must be a non-empty list")

    documented_lanes: set[str] = set()
    seen_uf_ids: set[str] = set()
    for uf in unsupported_features:
        if not isinstance(uf, dict):
            raise LedgerError("Each unsupported_features entry must be an object")
        uf_id = uf.get("id")
        if not isinstance(uf_id, str) or not uf_id or uf_id in seen_uf_ids:
            raise LedgerError(f"Invalid or duplicate unsupported feature id: {uf_id!r}")
        seen_uf_ids.add(uf_id)
        lane_id = uf.get("lane_id")
        if lane_id not in lanes_by_id:
            raise LedgerError(f"{uf_id}: unknown lane_id {lane_id!r}")
        if uf.get("evidence_class") != lanes_by_id[lane_id]["evidence_class"]:
            raise LedgerError(f"{uf_id}: evidence_class does not match lane {lane_id}")
        if uf.get("status") not in ALLOWED_UNSUPPORTED_STATUSES:
            raise LedgerError(f"{uf_id}: invalid status {uf.get('status')!r}")
        affected = _require_non_neg_int(uf, "affected_count", uf_id)
        if affected == 0:
            raise LedgerError(f"{uf_id}: affected_count must be > 0")
        if not isinstance(uf.get("feature"), str) or not uf["feature"].strip():
            raise LedgerError(f"{uf_id}: missing feature description")
        if not isinstance(uf.get("reason"), str) or not uf["reason"].strip():
            raise LedgerError(f"{uf_id}: missing reason")
        documented_lanes.add(lane_id)

    for lane_id, lane in lanes_by_id.items():
        if lane["unsupported"] > 0 or lane["skipped"] > 0 or lane["not_run"] > 0:
            if lane_id not in documented_lanes:
                raise LedgerError(
                    f"{lane_id}: has unsupported/skipped/not_run cases but no entry in unsupported_features"
                )

    return {
        "wpt_revision": pins["wpt_revision"],
        "test262_revision": pins["test262_revision"],
        "lane_count": len(lanes),
        "merged_zig_slices": merged_slices_count,
        "unsupported_feature_entries": len(unsupported_features),
        "lanes": {
            lid: {
                "evidence_class": l["evidence_class"],
                "denominator": l["denominator"],
                "exercised": l["exercised"],
                "passed": l["passed"],
                "mismatches": l["mismatches"],
                "unsupported": l["unsupported"],
                "skipped": l["skipped"],
                "not_run": l["not_run"],
            }
            for lid, l in lanes_by_id.items()
        },
    }


def check_regression(baseline: dict[str, Any], candidate: dict[str, Any]) -> list[str]:
    """Compare candidate against accepted baseline. Returns list of regression errors (empty = OK)."""
    errors: list[str] = []
    if baseline["pins"]["wpt_revision"] != candidate["pins"]["wpt_revision"]:
        errors.append("WPT revision changed between baseline and candidate")
    if baseline["pins"]["test262_revision"] != candidate["pins"]["test262_revision"]:
        errors.append("Test262 revision changed between baseline and candidate")
    if baseline["pins"]["census_sha256"] != candidate["pins"]["census_sha256"]:
        errors.append("Pinned census SHA-256 changed between baseline and candidate")

    base_lanes = {l["id"]: l for l in baseline["lanes"]}
    cand_lanes = {l["id"]: l for l in candidate["lanes"]}

    for lid, b in base_lanes.items():
        if lid not in cand_lanes:
            errors.append(f"Lane removed in candidate: {lid}")
            continue
        c = cand_lanes[lid]
        if b["evidence_class"] != c["evidence_class"]:
            errors.append(f"{lid}: evidence_class changed from {b['evidence_class']} to {c['evidence_class']}")
        if b["unit"] != c["unit"]:
            errors.append(f"{lid}: unit changed from {b['unit']} to {c['unit']}")
        if b["denominator"] != c["denominator"]:
            errors.append(f"{lid}: denominator drifted from {b['denominator']} to {c['denominator']}")
        if c["passed"] < b["passed"]:
            errors.append(f"{lid}: passed regressed from {b['passed']} to {c['passed']}")
        if c["mismatches"] > b["mismatches"]:
            errors.append(f"{lid}: mismatches increased from {b['mismatches']} to {c['mismatches']}")
        if c["exercised"] < b["exercised"]:
            errors.append(f"{lid}: exercised count dropped from {b['exercised']} to {c['exercised']}")

    if "merged_zig_slices" in baseline:
        base_slices = {s["id"] for s in baseline["merged_zig_slices"].get("slices", [])}
        cand_slices = {s["id"] for s in candidate.get("merged_zig_slices", {}).get("slices", [])}
        for sid in sorted(base_slices - cand_slices):
            errors.append(f"Merged Zig slice removed in candidate: {sid}")

    return errors


def render_markdown(ledger: dict[str, Any]) -> str:
    """Render deterministic Markdown report with strict evidence-class separation."""
    pins = ledger["pins"]
    lanes_by_id = {lane["id"]: lane for lane in ledger["lanes"]}
    lines = [
        "# Pinned WPT HTML/CSS/DOM Compatibility & Unsupported-Feature Ledger",
        "",
        "This report is generated deterministically from `wpt_compat_ledger.json` and verified",
        "against `visual-v34/full-suite-census.json`. Evidence classes are strictly separated:",
        "**parser subset**, **offline fixtures**, **real browser evidence**, and **standards compliance**",
        "are never pooled into a combined score.",
        "",
        f"- **Pinned WPT revision:** `{pins['wpt_revision']}` (manifest v{pins['wpt_manifest_version']}, SHA-256 `{pins['wpt_manifest_sha256'][:16]}...`)",
        f"- **Pinned Test262 revision:** `{pins['test262_revision']}`",
        f"- **Standards compliance claimed:** `false`",
        f"- **Hidden fallback to reference browser:** `false` (all lanes)",
        "",
        "## Compatibility Accounting by Evidence Class",
        "",
        "| Lane | Evidence Class | Unit | Exercised | Passed | Mismatches | Inconclusive | Unsupported | Skipped | Not Run | Denominator | Pass % of Full |",
        "|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]

    for lane in ledger["lanes"]:
        pct = 100.0 * lane["passed"] / lane["denominator"]
        lines.append(
            f"| `{lane['id']}` | `{lane['evidence_class']}` | `{lane['unit']}` "
            f"| {lane['exercised']:,} | {lane['passed']:,} | {lane['mismatches']:,} "
            f"| {lane['inconclusive']:,} | {lane['unsupported']:,} | {lane['skipped']:,} "
            f"| {lane['not_run']:,} | {lane['denominator']:,} | {pct:.2f}% |"
        )

    if "merged_zig_slices" in ledger:
        ms = ledger["merged_zig_slices"]
        lines.extend([
            "",
            "## Newly Merged Zig Slices (Offline Fixture Evidence — Non-Poolable)",
            "",
            f"Audited range on `zig`: `{ms['base_sha'][:8]}`..`{ms['head_sha'][:8]}`. "
            "Each slice is accounted strictly as `offline_fixture` evidence with `wpt_credit_claimed: false`.",
            "",
            "| Slice ID | Lane | Commits | Passed / Exercised | Non-Poolable With | WPT Credit | Summary |",
            "|---|---|---|---:|---|---|---|",
        ])
        for sl in ms["slices"]:
            lane = lanes_by_id[sl["lane_id"]]
            commit_str = ", ".join(f"`{sha[:8]}`" for sha in sl["commits"])
            lines.append(
                f"| `{sl['id']}` | `{sl['lane_id']}` | {commit_str} "
                f"| {lane['passed']:,} / {lane['exercised']:,} "
                f"| `{sl['non_poolable_with']}` | `false` | {sl['summary']} |"
            )

    lines.extend([
        "",
        "## Non-Poolable Overlaps",
        "",
    ])
    for ov in ledger["non_poolable_overlaps"]:
        lines.append(f"- **`{ov['primary_lane']}` vs `{ov['overlapping_lane']}`:** {ov['reason']}")

    lines.extend([
        "",
        "## Documented Unsupported, Skipped, and Not-Run Features",
        "",
        "| Feature ID | Lane | Evidence Class | Status | Affected | Reason |",
        "|---|---|---|---|---:|---|",
    ])
    for uf in ledger["unsupported_features"]:
        lines.append(
            f"| `{uf['id']}` | `{uf['lane_id']}` | `{uf['evidence_class']}` "
            f"| `{uf['status']}` | {uf['affected_count']:,} | {uf['reason']} |"
        )
    lines.append("")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_verify = sub.add_parser("verify", help="Verify ledger invariants against pinned census")
    p_verify.add_argument("--ledger", type=Path, default=DEFAULT_LEDGER)
    p_verify.add_argument("--census", type=Path, default=DEFAULT_CENSUS)
    p_verify.add_argument("--check-md", type=Path, default=None)

    p_diff = sub.add_parser("diff", help="Verify candidate ledger and check regressions against baseline")
    p_diff.add_argument("--baseline", type=Path, required=True)
    p_diff.add_argument("--candidate", type=Path, required=True)
    p_diff.add_argument("--census", type=Path, default=DEFAULT_CENSUS)

    p_md = sub.add_parser("render-md", help="Render deterministic Markdown ledger report")
    p_md.add_argument("--ledger", type=Path, default=DEFAULT_LEDGER)
    p_md.add_argument("--census", type=Path, default=DEFAULT_CENSUS)
    p_md.add_argument("--output", type=Path, default=DEFAULT_MARKDOWN)

    args = parser.parse_args(argv)
    census, census_sha = load_json_with_sha256(args.census)

    if args.cmd == "verify":
        ledger, _ = load_json_with_sha256(args.ledger)
        summary = validate_ledger(ledger, census, census_sha)
        if args.check_md is not None:
            expected_md = render_markdown(ledger)
            actual_md = args.check_md.read_text(encoding="utf-8")
            if actual_md != expected_md:
                raise LedgerError(f"Markdown report drift detected in {args.check_md}")
        print(json.dumps(summary, indent=2))
        return 0

    if args.cmd == "diff":
        base_ledger, _ = load_json_with_sha256(args.baseline)
        cand_ledger, _ = load_json_with_sha256(args.candidate)
        validate_ledger(base_ledger, census, census_sha)
        validate_ledger(cand_ledger, census, census_sha)
        regressions = check_regression(base_ledger, cand_ledger)
        if regressions:
            for msg in regressions:
                print(f"REGRESSION: {msg}", file=sys.stderr)
            return 1
        print("OK: zero regressions detected.")
        return 0

    if args.cmd == "render-md":
        ledger, _ = load_json_with_sha256(args.ledger)
        validate_ledger(ledger, census, census_sha)
        rendered = render_markdown(ledger)
        args.output.write_text(rendered, encoding="utf-8")
        print(f"Wrote {args.output} ({len(rendered)} bytes)")
        return 0

    return 2


if __name__ == "__main__":
    raise SystemExit(main())
