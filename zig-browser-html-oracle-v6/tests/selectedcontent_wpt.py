"""Replay the previously excluded inert selectedcontent WPT lane and holdouts."""
import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "zig-browser-compliance-v5" / "standards"))
from wide_html import (
    ACTIVE, DENY, INERT_STARTS, NAMED_UNSAFE, PIN, REVISION, START_TAG,
    chromium_identity, chromium_reference, difference, digest, load_inventory,
    native_reference, object_id, split_fixture_fields, upstream_projection,
)

HOLDOUTS = {
'disabled': '<select><button><selectedcontent></selectedcontent></button><option disabled>A<option>B',
'disabled-group':'<select><button><selectedcontent></selectedcontent></button><optgroup disabled><option>A</optgroup><optgroup><option>B</optgroup>',
'last-explicit':'<select><button><selectedcontent></selectedcontent></button><option selected>A<option selected disabled>B',
'list-size':'<select size=3><button><selectedcontent>seed</selectedcontent></button><option>A<option>B',
'multiple':'<select multiple><button><selectedcontent>seed</selectedcontent></button><option>A<option selected>B',
'non-button':'<select><div><selectedcontent>seed</selectedcontent></div><option>A',
'outside':'<selectedcontent>seed</selectedcontent><select><option>A',
'within-option':'<select><option>A<selectedcontent>seed</selectedcontent><option>B',
'two-targets':'<select><button><selectedcontent>first</selectedcontent><selectedcontent>second</selectedcontent></button><option>A',
'size-plus':'<select size="+2extra"><button><selectedcontent>seed</selectedcontent></button><option>A',
'all-disabled':'<select><button><selectedcontent>seed</selectedcontent></button><option disabled>A',
'empty':'<select><button><selectedcontent>seed</selectedcontent></button>',
'list-selected':'<select size=3><button><selectedcontent>seed</selectedcontent></button><option selected>A',
'nested-target':'<select><button><selectedcontent>outer<selectedcontent>inner</selectedcontent></selectedcontent></button><option>A',
'group-unrelated':'<select><button><selectedcontent></selectedcontent></button><datalist><option>A</datalist><option>B',
'optgroup-nesting':'<select><button><selectedcontent></selectedcontent></button><optgroup><div><option>A</div></optgroup><option>B',
}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "source-files", "chromium", "baseline", "candidate", "output"):
        ap.add_argument("--" + name, type=Path, required=True)
    a = ap.parse_args()
    exe, version, sha = chromium_identity(a.chromium, PIN)
    rows = []
    verified_files = 0
    records = 0
    for path, oid in load_inventory(a.source):
        body = (a.source_files / path).read_bytes()
        if object_id(body) != oid:
            raise ValueError(f"Unexpected Git blob: {path}")
        verified_files += 1
        for i, f in enumerate(split_fixture_fields(body), 1):
            records += 1
            if not {"data", "document", "errors"} <= f.keys():
                continue
            if "document-fragment" in f or "script-on" in f or NAMED_UNSAFE.search(Path(path).name):
                continue
            raw = f["data"].removesuffix(b"\n")
            source = raw.decode("utf-8")
            tags = {m[1].lower() for m in START_TAG.finditer(source)}
            if "selectedcontent" not in tags or tags - INERT_STARTS != {"selectedcontent"}:
                continue
            if DENY.search(source) or ACTIVE.search(source):
                continue
            rows.append(dict(
                id=f"{Path(path).name}:{i:04d}", source=source, source_sha256=digest(raw), git_blob=oid,
                expected=upstream_projection(f["document"].decode("utf-8").split("\n"))))
    if not rows:
        raise ValueError("No enrolled pinned cases")
    rows.extend({"id": name, "source": html, "source_sha256": digest(html.encode())}
                for name, html in HOLDOUTS.items())
    reference = chromium_reference(exe, rows)
    results = []
    for row in rows:
        browser = reference[row["id"]]
        baseline = native_reference(a.baseline.resolve(), row["source"])
        candidate = native_reference(a.candidate.resolve(), row["source"])
        expected = row.get("expected")
        results.append({
            **{k: row[k] for k in ("id", "source_sha256", "git_blob") if k in row},
            "baseline_matches_chromium": baseline == browser,
            "candidate_matches_chromium": candidate == browser,
            "chromium_matches_upstream": None if expected is None else browser == expected,
            "baseline_matches_upstream": None if expected is None else baseline == expected,
            "candidate_matches_upstream": None if expected is None else candidate == expected,
            "baseline_chromium_first_difference": difference(browser, baseline),
            "candidate_chromium_first_difference": difference(browser, candidate),
        })
    report = {"schema": 1, "revision": REVISION, "verified_files": verified_files,
              "all_inventory_records": records, "chromium": {"version": version, "sha256": sha},
              "scope": "Detailed inert document projection, single-select initial selection only; no DOM updates. Multiple behavior is pinned Chromium preservation, not current spec conformance.",
              "results": results}
    a.output.write_text(json.dumps(report, indent=2) + "\n")
    for lane, picked in (("WPT", [r for r in results if "git_blob" in r]),
                         ("holdouts", [r for r in results if "git_blob" not in r])):
        print(lane, len(picked), sum(r["baseline_matches_chromium"] for r in picked),
              sum(r["candidate_matches_chromium"] for r in picked))
    return int(any(not r["candidate_matches_chromium"] or r["candidate_matches_upstream"] is False
                   for r in results))


if __name__ == "__main__":
    raise SystemExit(main())
