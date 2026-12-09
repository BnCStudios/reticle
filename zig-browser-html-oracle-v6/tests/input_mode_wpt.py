"""Replay safely inert input-related WPT tree cases on the original pin."""
import argparse
from collections import Counter
from html import unescape
import json
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "zig-browser-compliance-v5" / "standards"))
from wide_html import (
    ACTIVE, DENY, INERT_STARTS, NAMED_UNSAFE, PIN, REVISION, START_TAG,
    OutsideProjection, chromium_identity, chromium_reference, difference, digest,
    load_inventory, native_reference, object_id, split_fixture_fields, upstream_projection,
)
from wide_html_fragments_v16 import chromium_fragments, native_fragment

# Only harmless name/type attributes. No src, formaction, handlers, URLs,
# numeric markup entities outside these values or image-state controls.
INPUT_START = re.compile(r"<input(?=[\s/>])", re.ASCII | re.I)
INPUT_TAG = re.compile(
    r"""<input(?:[ \t\r\n\f]+(?:type|name)(?:[ \t\r\n\f]*=[ \t\r\n\f]*(?:"[ A-Za-z0-9#&;_-]*"|'[ A-Za-z0-9#&;_-]*'|[A-Za-z0-9#&;_-]+))?)*[ \t\r\n\f]*/?>""",
    re.ASCII | re.I)

HOLDOUTS = {
    "table-hidden-skips-formatting-reconstruction": ("<p><b>x</p><table><input type=hidden>", None),
    "table-ordinary-reconstructs-formatting": ("<p><b>x</p><table><input type=text>", None),
    "table-ordinary": ("<table><input><tr><td>cell", None),
    "table-duplicate-type-first-hidden": ("<table><input TYPE=HiDdEn type=text>", None),
    "table-duplicate-type-first-text": ("<table><input type=text TYPE=hidden>", None),
    "table-trailing-space-is-not-hidden": ("<table><input type='hidden '>", None),
    "table-entity-decoded-hidden": ("<table><input type='hidd&#101;n'><tr><td>cell", None),
    "table-cell-ordinary-is-in-flow": ("<table><tr><td><input type=text></td>", None),
    "table-row-mixed-controls": ("<table><tbody><tr><input><input type=hidden><td>cell", None),
    "select-closes-option-and-optgroup": ("<select><optgroup><option>before<input>after", None),
    "select-hidden-still-closes": ("<select><option>before<input type=hidden>after", None),
    "fragment-select-remains-context": ("before<input type=hidden><option>after", "select"),
    "fragment-authored-select-closes": ("<select><option>before<input>after", "div"),
    "fragment-input-in-textarea-is-text": ("<input>after", "textarea"),
}


def safely_enrolled(source):
    starts = list(INPUT_START.finditer(source))
    if not starts or any(INPUT_TAG.match(source, m.start()) is None for m in starts):
        return False
    # The only newly allowed tag is input; the exact matched grammar leaves
    # no way to obtain image-state input (even by character reference).
    if any("image" in unescape(m.group(0)).lower() or re.search(r"&(?!#101;)", m.group(0))
           for m in INPUT_TAG.finditer(source)):
        return False
    previous_source = INPUT_START.sub("<span", source)
    tags = {m[1].lower() for m in START_TAG.finditer(previous_source)}
    return not (tags - INERT_STARTS or DENY.search(source) or ACTIVE.search(previous_source))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "source-files", "chromium", "baseline", "candidate", "output"):
        ap.add_argument("--" + name, type=Path, required=True)
    a = ap.parse_args()
    exe, version, sha = chromium_identity(a.chromium, PIN)
    rows, dispositions, counts = [], [], Counter()
    for path, oid in load_inventory(a.source):
        body = (a.source_files / path).read_bytes()
        if object_id(body) != oid:
            raise ValueError(f"Unexpected Git blob: {path}")
        counts["verified_files"] += 1
        for i, f in enumerate(split_fixture_fields(body), 1):
            context = f.get("document-fragment")
            mode = "fragment" if context is not None else "document"
            counts[mode] += 1
            raw = f["data"].removesuffix(b"\n")
            source = raw.decode("utf-8")
            if not INPUT_START.search(source):
                continue
            row = dict(id=f"{Path(path).name}:{i:04d}", source_sha256=digest(raw),
                       git_blob=oid, mode=mode)
            if not {"data", "document", "errors"} <= f.keys():
                why = "format"
            elif "script-on" in f or NAMED_UNSAFE.search(Path(path).name):
                why = "script-or-unsafe"
            elif context is not None and context.strip() != b"select":
                why = "fragment-context-not-enrolled"
            elif not safely_enrolled(source):
                why = "outside-inert-input-grammar"
            else:
                try:
                    expected = upstream_projection(f["document"].decode("utf-8").split("\n"))
                except OutsideProjection:
                    why = "outside-upstream-projection"
                else:
                    rows.append({**row, "expected": expected, "source": source,
                                 "local_name": "select" if context else None})
                    continue
            dispositions.append({**row, "status": why})
    for name, (source, context) in HOLDOUTS.items():
        assert safely_enrolled(source), name
        rows.append({"id": name, "source": source, "source_sha256": digest(source.encode()),
                     "mode": "fragment" if context else "document", "local_name": context})
    doc, frag = [r for r in rows if r["mode"] == "document"], [r for r in rows if r["mode"] == "fragment"]
    for r in frag:
        r.update(namespace="html", raw=r["source"])
    chromium = {**chromium_reference(exe, doc), **chromium_fragments(exe, frag)}
    fields = ("id", "source_sha256", "git_blob", "mode")
    results = []
    for r in rows:
        native = (lambda binary: native_reference(binary, r["source"])) if r["mode"] == "document" else (
            lambda binary: native_fragment(binary, r))
        prev, new, ref = native(a.baseline.resolve()), native(a.candidate.resolve()), chromium[r["id"]]
        expected = r.get("expected")
        results.append({
            **{k: r[k] for k in fields if k in r},
            "status": "compared",
            "baseline_matches_chromium": prev == ref,
            "candidate_matches_chromium": new == ref,
            "chromium_matches_upstream": None if expected is None else ref == expected,
            "baseline_matches_upstream": None if expected is None else prev == expected,
            "candidate_matches_upstream": None if expected is None else new == expected,
            "baseline_chromium_first_difference": difference(ref, prev),
            "candidate_chromium_first_difference": difference(ref, new),
        })
    counts["input_records"] = len(dispositions) + sum("git_blob" in r for r in results)
    report = {"schema": 1, "revision": REVISION, "chromium": {"version": version, "sha256": sha},
              "inventory": counts, "excluded_input_records": dispositions, "results": results}
    a.output.write_text(json.dumps(report, indent=2) + "\n")
    for mode in ("document", "fragment"):
        for label, upstream in (("WPT", True), ("holdout", False)):
            picks = [r for r in results if r["mode"] == mode and ("git_blob" in r) == upstream]
            print(mode, label, len(picks), sum(r["baseline_matches_chromium"] for r in picks),
                  sum(r["candidate_matches_chromium"] for r in picks))
    return int(any(not r["candidate_matches_chromium"] or
                   (r["chromium_matches_upstream"] and not r["candidate_matches_upstream"])
                   for r in results))


if __name__ == "__main__":
    raise SystemExit(main())
