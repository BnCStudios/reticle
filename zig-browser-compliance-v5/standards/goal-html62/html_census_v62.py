"""Compare pinned WPT inert document/fragment trees without executing fixtures.

Document observations cover element/text, attributes, namespaces, parent links,
comments, processing instructions and nested template contents. Fragment scope
covers element/text and attributes only and refuses expected nested template
contents or other unrepresentable projection rows. Doctype, parse errors,
active-script documents, live browsing behavior and HTML APIs are not scored.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import sys

HERE = Path(__file__).resolve().parent
STANDARDS = next((p for p in (HERE, *HERE.parents) if (p/"wide_html.py").is_file()), None)
if STANDARDS is None:
    raise RuntimeError("Put this comparator under zig-browser-compliance-v5/standards")
sys.path[:0] = [str(STANDARDS), str(STANDARDS.parents[1]/"zig-browser-html-oracle-v6/tests")]
from instruction_wpt import chromium, expected_rows, native
from wide_html import (INERT_STARTS, NAMED_UNSAFE, PIN, PREFIX, REVISION, START_TAG,
                       OutsideProjection, chromium_identity, difference, digest,
                       load_inventory, object_id, split_fixture_fields, upstream_projection)
from wide_html_fragments_v16 import CONTEXT, chromium_fragments, native_fragment

# Fixed offline parser-only grammar. All resource and event attributes stay
# closed. Even opener tags such as script and frame are fed only as escaped
# JSON into detached DOMParser data under a default-src 'none' harness.
ADMITTED = INERT_STARTS | set("""
foo foob fooc qux x potato xyz:abc track image keygen isindex selectedcontent asdf bdy
altglyph altglyphdef altglyphitem animatecolor animatemotion animatetransform clippath
feblend fecolormatrix fecomponenttransfer fecomposite feconvolvematrix
fediffuselighting fedisplacementmap fedistantlight fedropshadow feflood fefunca
fefuncb fefuncg fefuncr fegaussianblur feimage femerge femergenode femorphology
feoffset fepointlight fespecularlighting fespotlight fetile feturbulence
foreignobject glyphref lineargradient radialgradient textpath solidcolor
input meta frame img noscript script style bar dcell missing_glyph hkern postfield food
""".split())
BLOCKED = re.compile(r"\b(?:src|srcset|href|action|formaction|poster|data|style|on[a-z]+|"
                     r"background|manifest|ping|codebase|archive|profile|srcdoc|http-equiv|"
                     r"shadowrootmode|is)\s*=|javascript\s*:|https?://|@\s*import|"
                     r"\burl\s*\(|(?:data|vbscript|file)\s*:", re.I)
BLOCKED_CONTEXT = {"script", "iframe", "style", "object", "embed", "noembed",
                   "noframes", "noscript"}


def inventory(source, source_files):
    files, admitted, excluded = [], [], []
    for path, oid in load_inventory(source):
        body = (source_files/path).read_bytes()
        if object_id(body) != oid:
            raise ValueError(f"Unexpected pinned Git blob for {path}")
        name = path.removeprefix(PREFIX)
        fields = list(split_fixture_fields(body))
        if len(fields) != len(re.findall(br"(?m)^#data\n", body)):
            raise ValueError(f"Fixture framing/count mismatch for {path}")
        files.append({"path": path, "git_blob": oid, "sha256": digest(body), "records": len(fields)})
        for i, case in enumerate(fields, 1):
            raw = case["data"].removesuffix(b"\n")
            frag = "document-fragment" in case
            row = {"id": f"{name}:{i:04d}", "git_blob": oid, "source_sha256": digest(raw),
                   "fragment": frag}
            text = raw.decode("utf-8")
            tags = {m[1].lower() for m in START_TAG.finditer(text)}
            if NAMED_UNSAFE.search(name) or "script-on" in case:
                disposition = "excluded_named_unsafe_or_script_enabled"
            elif not {"errors", "document"} <= case.keys():
                disposition = "excluded_unknown_fixture_format"
            elif BLOCKED.search(text) or not tags <= ADMITTED:
                disposition = "excluded_resource_or_closed_tag_grammar"
            else:
                context = CONTEXT.fullmatch(case["document-fragment"].decode().strip()) if frag else None
                if frag and (not context or context[2] in BLOCKED_CONTEXT):
                    disposition = "excluded_fragment_context"
                else:
                    try:
                        expected = (upstream_projection if frag else expected_rows)(
                            case["document"].decode().split("\n"))
                    except (OutsideProjection, ValueError):
                        disposition = "excluded_upstream_projection"
                    else:
                        row.update(source=text, expected=expected)
                        if frag:
                            row.update(namespace=context[1] or "html", local_name=context[2], raw=text)
                        admitted.append(row)
                        continue
            excluded.append({**row, "status": disposition})
    ids = [r["id"] for r in [*admitted, *excluded]]
    if len(files) != 62 or len(ids) != 1973 or len(set(ids)) != len(ids):
        raise ValueError("Malformed pinned fixture census")
    return files, admitted, excluded


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "source-files", "chromium", "baseline", "candidate",
                 "baseline-diagnostic", "candidate-diagnostic", "output"):
        ap.add_argument(f"--{name}", type=Path, required=True)
    a = ap.parse_args()
    exe, version, chrome_sha = chromium_identity(a.chromium, PIN)
    files, rows, excluded = inventory(a.source, a.source_files)
    docs = chromium(exe, [r for r in rows if not r["fragment"]])
    fragments = chromium_fragments(exe, [r for r in rows if r["fragment"]])
    results = []
    for r in rows:
        frag = r["fragment"]
        ref = (fragments if frag else docs)[r["id"]]
        expected = r["expected"]
        before = native_fragment(a.baseline,r) if frag else native(a.baseline_diagnostic,r["source"])
        after = native_fragment(a.candidate,r) if frag else native(a.candidate_diagnostic,r["source"])
        results.append({**{k:r[k] for k in ("id","git_blob","source_sha256","fragment")},
                        "status": "compared",
                        "baseline_matches_upstream": before == expected,
                        "baseline_matches_chromium": before == ref,
                        "candidate_matches_upstream": after == expected,
                        "candidate_matches_chromium": after == ref,
                        "chromium_matches_upstream": ref == expected,
                        "current_chromium_difference": difference(ref,after),
                        "current_upstream_difference": difference(expected,after),
                        "previous_chromium_difference": difference(ref,before)})
    keys = sorted(k for k in results[0] if "_matches_" in k)
    stats = {lane: {"compared":len(picked),**{k:sum(r[k] for r in picked) for k in keys}}
             for lane,picked in (("document",[r for r in results if not r["fragment"]]),
                                 ("fragment",[r for r in results if r["fragment"]]),("all",results))}
    old = {r["id"] for r in results if r["baseline_matches_chromium"] and r["baseline_matches_upstream"]}
    new = {r["id"] for r in results if r["candidate_matches_chromium"] and r["candidate_matches_upstream"]}
    out = {"revision":REVISION,"chromium":{"version":version,"sha256":chrome_sha},
           "native_sha256":{n:digest(getattr(a,n).read_bytes()) for n in
                            ("baseline","candidate","baseline_diagnostic","candidate_diagnostic")},
           "population":1973,"scope":__doc__,"stats":stats,
           "causally_added_ids":sorted(new-old),"lost_ids":sorted(old-new),
           "reference_splits":sorted(r["id"] for r in results if not r["chromium_matches_upstream"]),
           "excluded_counts":dict(Counter(r["status"] for r in excluded)),
           "files":files,"excluded":excluded,"results":results}
    a.output.write_text(json.dumps(out,ensure_ascii=True,indent=2)+"\n",encoding="utf-8")
    print(json.dumps({k:out[k] for k in ("stats","excluded_counts","causally_added_ids",
                                        "lost_ids","reference_splits")},indent=2))
    return int(bool(old-new) or any(r["chromium_matches_upstream"] and not r["candidate_matches_upstream"] for r in results))


if __name__ == "__main__":
    raise SystemExit(main())
