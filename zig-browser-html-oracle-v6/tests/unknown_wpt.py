"""Verify inert unknown/malformed element names over the exact pinned WPT tree inventory."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "zig-browser-compliance-v5" / "standards"))
from template_contents_wpt import (
    ACTIVE, DENY, INERT_STARTS, NAMED_UNSAFE, PIN, REVISION, START_TAG,
    chromium_identity, chromium_templates, digest, native as native_document,
    object_id, project_expected, split_fixture_fields,
)
from wide_html import PREFIX, difference, load_inventory
from input_mode_wpt import safely_enrolled
from wide_html_fragments_v16 import chromium_fragments, native_fragment

# Explicit sterile names: do not broaden this to arbitrary standard, resource,
# custom, namespaced, or future elements. These labels include ordinary unknown
# names, legacy unknown names, comparison characters in malformed tag names
# and unknown names with colon; the backing browser documents are detached.
UNKNOWN = frozenset("""
foo foob fooc food potato bar sarcAsm spacer asdf dummy bdy xyz:abc
test thisisasillytestelementnametomakesurecrazytagnamesareparsedcorrectly
x z a:b div<div di xh<optgroup dcell postfield missing_glyph hkern
""".lower().split())
CONTEXT = re.compile(r"(?:(svg|math) )?([a-z][a-z0-9-]*)\Z")
HOLDOUTS = {
    "template-context-column": ("template", "<col> 	 <col>drop</col><span>still drop</span>"),
    "template-context-cell": ("template", "<td>x</td></table><td>y"),
    "template-context-row": ("template", "<tr></tr><td>inner"),
    "template-context-nested-column": ("template", "<tr></tr><template><col>drop</template><td>inner"),
    "template-context-caption": ("template", "<caption>x</caption><tr><td>cell"),
    "template-context-body": ("template", "<em><tr ignored>text</tr></em>"),
    "template-context-ignored-end": ("template", "</template><td>x"),
    "div-context-nested-fragment": ("div", "<template><p>inert</template><span>ordinary</span>"),
    "svg-template-ordinary-children": ("div", "<svg><template><circle></circle></template></svg>"),
}
SHADOW = re.compile(r"\bshadowroot[a-z]*\b", re.I | re.ASCII)


def collect(tree, source):
    rows = []
    counts = Counter()
    for path, blob in load_inventory(tree):
        body = (source / path).read_bytes()
        if object_id(body) != blob:
            raise ValueError(f"Changed fixture: {path}")
        counts["pinned_blobs"] += 1
        for ordinal, fields in enumerate(split_fixture_fields(body), 1):
            counts["pinned_records"] += 1
            raw = fields.get("data", b"").removesuffix(b"\n")
            try:
                source_text = raw.decode("utf-8")
            except UnicodeError:
                continue
            tags = {m.group(1).lower() for m in START_TAG.finditer(source_text)}
            context = fields.get("document-fragment")
            template_context = context is not None and context.strip() == b"template"
            if not tags & UNKNOWN and not template_context:
                continue
            ident = f"{path.removeprefix(PREFIX)}:{ordinal:04d}"
            info = {"id": ident, "git_blob": blob, "source_sha256": digest(raw)}
            if NAMED_UNSAFE.search(ident) or "script-on" in fields:
                rows.append({**info, "status": "excluded_script_or_unsafe"})
                continue
            # Reuse the existing form-control adapter's narrow, exact tag
            # grammar. No new resource-capable tag or attribute is accepted.
            safe_inputs = template_context and safely_enrolled(source_text)
            if ((DENY.search(source_text) or ACTIVE.search(source_text)) and not safe_inputs) or SHADOW.search(source_text):
                rows.append({**info, "status": "excluded_active_or_resource"})
                continue
            if not tags <= INERT_STARTS | UNKNOWN | ({"input"} if safe_inputs else set()):
                rows.append({**info, "status": "excluded_tag"})
                continue
            if context is not None:
                match = CONTEXT.fullmatch(context.strip().decode())
                if not match or (match[1] is None and match[2] not in INERT_STARTS):
                    rows.append({**info, "status": "excluded_context"})
                    continue
                info.update(namespace=match[1] or "html", local_name=match[2], context=context.strip().decode(), raw=source_text)
            expected = project_expected(fields["document"].decode("utf-8").split("\n"))
            rows.append({**info, "status": "ready", "source": source_text, "expected": expected})
    if len({row["id"] for row in rows}) != len(rows):
        raise ValueError("Repeated fixture identifier")
    for label, (context, source_text) in HOLDOUTS.items():
        if DENY.search(source_text) or ACTIVE.search(source_text) or SHADOW.search(source_text):
            raise ValueError(f"Outside holdout grammar: {label}")
        rows.append(dict(id=label, status="ready", source=source_text, raw=source_text, expected=None,
                         namespace="html", local_name=context, context=context, source_sha256=digest(source_text.encode())))
    return counts, rows


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("git", "source", "document", "fragment", "baseline-fragment", "chrome", "output"):
        p.add_argument(f"--{arg}", required=True, type=Path)
    args = p.parse_args()
    exe, ver, browser_digest = chromium_identity(args.chrome, PIN)
    counts, rows = collect(args.git, args.source)
    docs = [r for r in rows if r["status"] == "ready" and "context" not in r]
    fragments = [r for r in rows if r["status"] == "ready" and "context" in r]
    observed = chromium_templates(exe, docs) | chromium_fragments(exe, fragments, include_template_contents=True)
    for row in rows:
        if row["status"] != "ready":
            continue
        expected = row.pop("expected")
        chrome = observed[row["id"]]
        native = native_fragment(args.fragment.resolve(), row, include_template_contents=True) if "context" in row else native_document(args.document.resolve(), row["source"])
        base = native_fragment(args.baseline_fragment.resolve(), row) if "context" in row else None
        row.update(status="compared",
                   chrome_upstream=None if expected is None else chrome == expected,
                   zig_upstream=None if expected is None else native == expected,
                   zig_chrome=native == chrome,
                   baseline_matches_chromium=None if base is None else base == chrome)
        for key in ("source", "raw", "namespace", "local_name"):
            row.pop(key, None)
        if not row["zig_chrome"]:
            row["first_diff_chrome"] = difference(chrome, native)
            row["first_diff_upstream"] = None if expected is None else difference(expected, native)
    pinned = [r for r in rows if "git_blob" in r]
    counts.update(Counter(row["status"] for row in pinned))
    counts.update(
        agreeing_reference_matches=sum(all(r.get(key) is True for key in ("chrome_upstream", "zig_upstream", "zig_chrome")) for r in pinned),
        interop_splits=sum(r.get("chrome_upstream") is False for r in pinned),
        zig_matches_neither=sum(r.get("zig_chrome") is False and r.get("zig_upstream") is False for r in pinned),
    )
    controls = [r for r in rows if "git_blob" not in r]
    counts.update(authored_controls=len(controls),
                  authored_baseline_passes=sum(r.get("baseline_matches_chromium") is True for r in controls),
                  authored_candidate_passes=sum(r.get("zig_chrome") is True for r in controls))
    report = {"schema": 1, "source_revision": REVISION, "chromium_version": ver,
              "chromium_executable_sha256": browser_digest,
              "executables": {k: digest(getattr(args, k).read_bytes())
                              for k in ("document", "fragment", "baseline_fragment")},
              "counts": counts, "cases": rows}
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(counts, indent=2))
    return int(counts["zig_matches_neither"] > 0 or counts["authored_candidate_passes"] != len(controls))


if __name__ == "__main__":
    sys.exit(main())
