"""Narrow, rights-free HTML null/CR/CDATA WPT tree comparisons.

File selection is not a safety decision. Revalidate every original input by
content and context before giving escaped data to the offline Chromium adapter.
No executable HTML, resource markup/URLs, live document or user information
are passed. Disabled-scripting oracle only; no script-enabled case scored.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import sys

HERE = Path(__file__).resolve().parent

# Immutable per-run discovery; the test may live under standards/goal-html* or
# be run elsewhere with PYTHONPATH pointing to the archived adapters.
for p in (HERE,*HERE.parents):
    if (p/"wide_html.py").is_file():
        sys.path[:0]=[str(p),str(p.parents[1]/"zig-browser-html-oracle-v6/tests")]
        break

from instruction_wpt import chromium, expected_rows, native
from wide_html import (PIN, PREFIX, REVISION, chromium_identity, difference, digest,
                       load_inventory, object_id, split_fixture_fields, upstream_projection)
from wide_html_fragments_v16 import chromium_fragments, native_fragment

FILES = {"plain-text-unsafe.dat","pending-spec-changes-plain-text-unsafe.dat"}
TAGS = set("html body frameset select plaintext svg foreignobject path p pre table tr td math mi mo mn ms mtext annotation-xml".split())
CONTEXTS = {"svg path":("svg","path"),"svg title":("svg","title"),"math ms":("math","ms"),
            "math annotation-xml":("math","annotation-xml"),"textarea":("html","textarea"),
            "title":("html","title"),"xmp":("html","xmp"),"plaintext":("html","plaintext"),
            "div":("html","div")}
TAG = re.compile(r"<\s*(?:/\s*)?([a-zA-Z][A-Za-z0-9:_-]*)",re.ASCII)
INTEGRATION_ATTR = re.compile(r'<annotation-xml[ \t\r\n\f]+encoding="text/html"(?=[ \t\r\n\f]*>)',re.ASCII|re.I)
BLOCK = re.compile(r"[:][/\\]|[@=]|\b(?:javascript|vbscript|data|file)\s*:|<\?xml",re.I|re.ASCII)

def safe(source,context):
    if len(source.encode("utf-8")) > 4096:
        return "excluded_size"
    if context is not None and (context not in CONTEXTS or "<" in source or ">" in source):
        return "excluded_fragment_context"
    guard=INTEGRATION_ATTR.sub("<annotation-xml",source)
    if BLOCK.search(guard):
        return "excluded_resource_or_attributes"
    if any(m[1].lower() not in TAGS for m in TAG.finditer(guard)):
        return "excluded_active_or_unapproved_name"
    return None

def collect(source, source_files):
    files, rows, excluded = [],[],[]
    for path,oid in load_inventory(source):
        name=path.removeprefix(PREFIX)
        if name not in FILES:continue
        raw=(source_files/path).read_bytes()
        if object_id(raw)!=oid:raise ValueError("WPT blob mismatch: "+path)
        fs=list(split_fixture_fields(raw))
        if len(fs)!=len(re.findall(br"(?m)^#data\n",raw)):raise ValueError(path)
        files.append(dict(path=path,git_blob=oid,sha256=digest(raw),records=len(fs)))
        for i,f in enumerate(fs,1):
            b=f["data"].removesuffix(b"\n")
            t=b.decode("utf-8")
            context=f["document-fragment"].decode().strip() if "document-fragment" in f else None
            row=dict(id=f"{name}:{i:04d}",git_blob=oid,source_sha256=digest(b),context=context)
            if "script-on" in f or not {"errors","document"}<=f.keys():
                excluded.append(dict(row,status="excluded_script_enabled_or_format"))
                continue
            if reason:=safe(t,context):
                excluded.append(dict(row,status=reason));continue
            if context is not None:
                ns,local_name=CONTEXTS[context]
                row.update(namespace=ns,local_name=local_name,raw=t)
            expected=(expected_rows if context is None else upstream_projection)(f["document"].decode().split("\n"))
            rows.append(dict(row,source=t,expected=expected))
    assert set(r["path"].removeprefix(PREFIX) for r in files)==FILES
    assert len({r["id"] for r in [*rows,*excluded]})==len(rows)+len(excluded)==54
    return files,rows,excluded

def main():
    a=argparse.ArgumentParser(description=__doc__)
    for n in ("source","source-files","chromium","baseline","candidate","baseline-diagnostic","candidate-diagnostic","output"):
        a.add_argument("--"+n,required=True,type=Path)
    p=a.parse_args()
    exe,version,sha=chromium_identity(p.chromium,PIN)
    files,rows,excluded=collect(p.source,p.source_files)
    # Imported reference adapters serialize sources as escaped JSON into the
    # nonce-pinned harness, parse detached, never attach them, and deny
    # resource access via CSP. No fixture contents are used as script.
    reference=chromium(exe,[r for r in rows if r["context"] is None])
    reference.update(chromium_fragments(exe,[r for r in rows if r["context"] is not None]))
    results=[]
    for r in rows:
        ref,expected=reference[r["id"]],r["expected"]
        b=native(p.baseline_diagnostic,r["source"]) if r["context"] is None else native_fragment(p.baseline,r)
        c=native(p.candidate_diagnostic,r["source"]) if r["context"] is None else native_fragment(p.candidate,r)
        results.append({k:r[k] for k in ("id","git_blob","source_sha256","context")}|
                       dict(status="compared",chromium_matches_upstream=ref==expected,
                            baseline_matches_chromium=b==ref,baseline_matches_upstream=b==expected,
                            candidate_matches_chromium=c==ref,candidate_matches_upstream=c==expected,
                            upstream_difference=difference(expected,c),chromium_difference=difference(ref,c)))
    score=lambda r,kind:r[kind+"_matches_chromium"] and r[kind+"_matches_upstream"] and r["chromium_matches_upstream"]
    old={r["id"] for r in results if score(r,"baseline")}
    new={r["id"] for r in results if score(r,"candidate")}
    out=dict(revision=REVISION,chromium={"version":version,"sha256":sha},population=54,compared=len(results),
             native_sha256={n:digest(getattr(p,n).read_bytes()) for n in ("baseline","candidate","baseline_diagnostic","candidate_diagnostic")},
             baseline_three_way=len(old),candidate_three_way=len(new),causal_fixed=sorted(new-old),lost=sorted(old-new),
             reference_splits=[r["id"] for r in results if not r["chromium_matches_upstream"]],
             native_distinct_disagreements=[r["id"] for r in results if r["chromium_matches_upstream"] and not r["candidate_matches_chromium"]],
             excluded_counts=dict(Counter(r["status"] for r in excluded)),files=files,excluded=excluded,results=results)
    p.output.write_text(json.dumps(out,ensure_ascii=True,indent=2)+"\n")
    print(json.dumps({k:v for k,v in out.items() if k not in {"results","files","native_sha256"}},indent=2))
    return int(bool(old-new))

if __name__=="__main__":
    raise SystemExit(main())
