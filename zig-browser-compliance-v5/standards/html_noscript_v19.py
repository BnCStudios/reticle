"""Pinned scripting-disabled head-noscript recovery evidence (not a full WPT run)."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re

from run_wpt_tree import chromium_reference, native_reference
from wide_html import (
    PIN, PREFIX, REVISION, chromium_identity, difference, digest, load_inventory,
    object_id, read_blob, split_fixture_fields, upstream_projection,
)

FIXTURE = PREFIX + "noscript01.dat"
# Whole-input grammar: no links, style attributes, scripts, APIs or resource
# tags; only the known harmless raw-text payload is admitted in a style element.
UNSAFE_METADATA = re.compile(r"<(?:bgsound|link|meta)\b", re.ASCII | re.I)
SAFE_CONTENT = re.compile(
    r"(?:<!--foo-->|<!doctype html>|<style>XXX</style>|</?(?:html|head|body|noscript|basefont|noframes|p|br|em)"
    r'(?: class="foo")?>|[A-Za-z0-9 \t\r\n&;#])+\Z', re.ASCII | re.I
)
CONTROLS = {
    "decoded_space_then_body_text": "<!doctype html><head><noscript>&#32; Text</noscript><p>Next",
    "encoded_markup_remains_text": "<!doctype html><head><noscript>&lt;em&gt; Text</noscript>",
    "nested_noscript_ignored_only_in_head": "<head><noscript><noscript>Inside</noscript><p>Next",
    "body_noscript_keeps_content": "<!doctype html><body><noscript><p>Inside</p></noscript><p>After",
    "head_text_comment_and_following_markup": "<head><noscript> \n<!--foo--><p>Text",
    "metadata_raw_text_unchanged": "<head><noscript><noframes>XXX</noscript></noframes></noscript>",
}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "source-files", "chromium", "baseline-zig", "zig", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    a = p.parse_args()
    git, source = a.source.resolve(strict=True), a.source_files.resolve(strict=True)
    oid = dict(load_inventory(git))[FIXTURE]
    body = read_blob(git, source, None, FIXTURE, oid)
    if body is None or object_id(body) != oid:
        raise ValueError("Missing or altered pinned fixture")
    rows, skipped = [], []
    for i, fields in enumerate(split_fixture_fields(body), 1):
        identity = f"noscript01.dat:{i:04d}"
        raw = fields["data"].removesuffix(b"\n")
        case = {"id":identity, "sha256":digest(raw), "kind":"pinned_fixture"}
        if "script-off" not in fields or "script-on" in fields or "document-fragment" in fields:
            skipped.append({**case, "status":"excluded_outside_scripting_disabled_document_mode"})
            continue
        text = raw.decode("utf-8")
        if UNSAFE_METADATA.search(text) or not SAFE_CONTENT.fullmatch(text):
            skipped.append({**case, "status":"excluded_resource_capable_or_outside_safe_grammar"})
            continue
        case["source"] = text
        case["expected"] = upstream_projection(fields["document"].decode("utf-8").split("\n"))
        rows.append(case)
    for name, text in CONTROLS.items():
        if not SAFE_CONTENT.fullmatch(text):
            raise ValueError("Unexpected authored fixture grammar")
        rows.append({"id":name, "sha256":digest(text.encode()), "source":text, "kind":"authored_control"})

    browser, version, sha = chromium_identity(a.chromium, PIN)
    reference = chromium_reference(browser, rows)
    baseline, candidate = a.baseline_zig.resolve(strict=True), a.zig.resolve(strict=True)
    observations = []
    for row in rows:
        old = native_reference(baseline, row["source"])
        new = native_reference(candidate, row["source"])
        chrome = reference[row["id"]]
        upstream = row.get("expected")
        observations.append({k:row[k] for k in ("id","sha256","kind")} | {
            "status":"compared", "baseline_matches_chromium":old==chrome, "zig_matches_chromium":new==chrome,
            "baseline_matches_upstream":None if upstream is None else old==upstream,
            "zig_matches_upstream":None if upstream is None else new==upstream,
            "chromium_matches_upstream":None if upstream is None else chrome==upstream,
            "baseline_to_chromium_first_difference":difference(chrome,old),
            "zig_to_chromium_first_difference":difference(chrome,new),
            "zig_to_upstream_first_difference":None if upstream is None else difference(upstream,new),
        })
    fields = ("baseline_matches_chromium", "zig_matches_chromium", "baseline_matches_upstream",
              "zig_matches_upstream", "chromium_matches_upstream")
    summary = {}
    for mode in ("pinned_fixture", "authored_control"):
        selected = [r for r in observations if r["kind"] == mode]
        summary[mode] = {"compared":len(selected), **{
            k:sum(r[k] is True for r in selected) for k in fields
            if mode == "pinned_fixture" or not k.endswith("_upstream")}}
    report={"schema":1, "scope":"Separate scripting-disabled document element/text/tree/attribute projection; not combined with frozen document or fragment denominators.",
            "fixture":{"path":FIXTURE,"source_revision":REVISION,"git_blob":oid,"sha256":digest(body),
                       "inventory":sum(r["kind"]=="pinned_fixture" for r in observations)+len(skipped)},
            "chromium":{"version":version,"launcher_sha256":sha},
            "executables":{"baseline_sha256":digest(baseline.read_bytes()),"candidate_sha256":digest(candidate.read_bytes())},
            "summary":summary, "exclusions":dict(Counter(r["status"] for r in skipped)),
            "rows":observations+skipped}
    a.output.parent.mkdir(parents=True, exist_ok=True)
    stage = a.output.with_name(a.output.name+".tmp")
    stage.write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n",encoding="utf-8")
    stage.replace(a.output)
    print(json.dumps(summary))
    return int(any(not r["zig_matches_chromium"] or r["zig_matches_upstream"] is False for r in observations))


if __name__ == "__main__":
    raise SystemExit(main())
