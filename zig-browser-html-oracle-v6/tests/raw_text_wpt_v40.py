"""Inert pinned WPT raw text/script data/RCDATA comparison. Never executes source."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re

from instruction_wpt import chromium, expected_rows, native
from wide_html_fragments_v16 import CONTEXT, chromium_fragments, native_fragment
from template_contents_wpt import (ACTIVE, DENY, DECLARATIVE_SHADOW, INERT_STARTS, NAMED_UNSAFE,
    PIN, REVISION, START_TAG, OutsideProjection, chromium_identity, difference, digest,
    load_inventory, object_id, split_fixture_fields)

RAW_NAMES = {"script", "style", "xmp", "textarea", "title", "iframe", "noembed", "noframes", "plaintext"}
RAW_START=re.compile(r"<("+ "|".join(sorted(RAW_NAMES))+r")(?=[\s/>])",re.ASCII|re.I)
INERT_ONLY_OPENERS=re.compile(r"<(script|style)(?=[\s/>])", re.ASCII|re.I)
RESOURCE_STYLE=re.compile(r"@\s*import|\burl\s*\(|\\[0-9a-f]{1,6}[\t \r\n\f]*",re.ASCII|re.I)
HOLDOUTS = {
    "script-end-dash-dash-after-open": "<body><script><!--><script></script><p>live",
    "script-end-dash-dash-extra-dash": "<body><script><!---><script></script><p>live",
    "script-escape-across-mixed-case-name": "<body><script><!--<ScRiPt>literal</sCriPt>more--></sCrIpT><p>live",
    "script-double-escape-name-boundary": "<body><script><!--<scriptx>literal</script><p>live",
    "script-escape-closing-attributes": "<body><script><!--a</sCrIpT fake='>'><p>live",
    "script-double-escape-bang-does-not-close": "<body><script><!--<script>--!></script>still--></script><p>live",
    "script-double-escape-trailing-partial-end": "<body><script><!--<script>literal</script",
    "script-entity-not-decoded": "<body><script>&amp;<span>&#65;</script><p>live",
    "style-entity-not-decoded": "<body><style>x&amp;y</style><p>live",
    "rcdata-title-decodes-references": "<head><title>a &lt; b <i></title></head><body><p>live",
    "rcdata-textarea-initial-newline-only-once": "<body><textarea>\r\n\n&amp;</textarea><p>live",
    "rawtext-title-closer-prefix-not-match": "<head><title>x</title-foo>y</title><body><p>live",
    "rawtext-xmp-can-persist-to-eof": "<body><xmp><p>&amp;</p></xmp",
    "rawtext-plain-text-includes-closing-spelling": "<body><plaintext>a</plaintext><p>live",
    "after-head-comment-and-script-restore": "<head></head><!--outer-one--><style>x</style><!--outer-two--><script>data</script><!--outer-three--><body>x",
    "after-head-instruction-and-template-restore": "<head></head><template><title>inner</title></template><?outer><title>after</title><!--outer--><body>x",
    "after-head-raw-whitespace-sibling": "<head></head><style>x</style> \n <body>live",
}


def safely_enrolled(source):
    # The only new resource-capable element names are script/style;
    # all source remains detached data under the Chromium harness CSP.
    # Source URLs, event handlers and any resource attributes stay denied.
    # Two script-data fixtures contain incomplete tag-like characters
    # immediately before the real end token. They cannot introduce an
    # active start tag and are allowed in the detached text observation.
    closed=re.sub(r"<script[\\']+(?=</script\b)"," ",source,flags=re.I)
    closed=INERT_ONLY_OPENERS.sub("<span",closed)
    return not(DENY.search(closed) or ACTIVE.search(closed) or DECLARATIVE_SHADOW.search(closed)
               or RESOURCE_STYLE.search(closed)
               or {m[1].lower() for m in START_TAG.finditer(closed)}-(INERT_STARTS | {"scriptx","foo"}))


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for name in ("source","source-files","chromium","baseline","candidate","baseline-fragment","candidate-fragment","output"):
        ap.add_argument("--"+name,type=Path,required=True)
    args=ap.parse_args()
    exe,version,sha=chromium_identity(args.chromium,PIN)
    counts,rows,excluded=Counter(),[],[]
    for path,oid in load_inventory(args.source):
        blob=(args.source_files/path).read_bytes()
        if object_id(blob)!=oid:
            raise ValueError(f"Unexpected Git blob {path}")
        counts["verified_files"]+=1
        for i,f in enumerate(split_fixture_fields(blob),1):
            counts["records"]+=1
            raw=f["data"].removesuffix(b"\n")
            source=raw.decode()
            context=f.get("document-fragment",b"").strip().decode()
            names={n.lower() for n in RAW_START.findall(source)}
            family=Path(path).name=="scriptdata01.dat"
            if not names and context not in RAW_NAMES and not family:
                continue
            fragment="document-fragment" in f
            row={"id":f"{Path(path).name}:{i:04d}","source_sha256":digest(raw),"git_blob":oid,
                 "lane":"fragment" if fragment else "family" if family else "broader", "raw_names":sorted(names)}
            if "script-on" in f or NAMED_UNSAFE.search(Path(path).name):
                status="excluded_script_mode_or_unsafe"
            elif fragment and ((match:=CONTEXT.fullmatch(context)) is None or match[2] in {"iframe","object","embed","noscript"}):
                status="excluded_fragment_context"
            elif not safely_enrolled(source):
                status="excluded_active_or_tag_grammar"
            else:
                try:
                    expected=expected_rows(f["document"].decode().split("\n"))
                except (OutsideProjection,ValueError):
                    status="excluded_upstream_projection"
                else:
                    if fragment:
                        # Detached fragment reference projects only elements
                        # and text. The admitted cases contain no expected
                        # comment or PI rows, only raw comment-like text.
                        if any(node["kind"] not in {"element","text"} for node in expected):
                            excluded.append({**row,"status":"excluded_fragment_metadata_projection"})
                            continue
                        row.update(namespace=match[1] or "html",local_name=match[2],raw=source,context=context)
                    rows.append({**row,"source":source,"expected":expected})
                    continue
            excluded.append({**row,"status":status})
    for name,source in HOLDOUTS.items():
        if not safely_enrolled(source):
            raise ValueError(f"Authored fixture outside closed grammar: {name}")
        rows.append({"id":name,"source":source,"source_sha256":digest(source.encode()),"lane":"holdout"})
    observed=chromium(exe,[r for r in rows if r["lane"]!="fragment"])
    observed.update(chromium_fragments(exe,[r for r in rows if r["lane"]=="fragment"]))
    results=[]
    for r in rows:
        if r["lane"]=="fragment":
            before=native_fragment(args.baseline_fragment.resolve(),r)
            after=native_fragment(args.candidate_fragment.resolve(),r)
        else:
            before=native(args.baseline,r["source"])
            after=native(args.candidate,r["source"])
        chrome=observed[r["id"]]
        exp=r.get("expected")
        results.append({**{k:r[k] for k in ("id","lane","source_sha256","git_blob","raw_names","context") if k in r},
            "status":"compared","baseline_matches_chromium":before==chrome,"candidate_matches_chromium":after==chrome,
            "baseline_matches_upstream":None if exp is None else before==exp,
            "candidate_matches_upstream":None if exp is None else after==exp,
            "chromium_matches_upstream":None if exp is None else chrome==exp,
            "baseline_chromium_first_difference":difference(chrome,before),
            "candidate_chromium_first_difference":difference(chrome,after),
            "candidate_upstream_first_difference":None if exp is None else difference(exp,after)})
    counts["identified_pinned_records"]=len(excluded)+sum("git_blob" in r for r in results)
    counts.update(Counter(r["status"] for r in excluded))
    summaries={}
    for lane in ("family","broader","fragment","holdout"):
        picked=[r for r in results if r["lane"]==lane]
        summaries[lane]={"compared":len(picked),**{k:sum(r[k] is True for r in picked)
                         for k in picked[0] if "_matches_" in k}}
    out={"schema":1,"revision":REVISION,"chromium":{"version":version,"sha256":sha},
         "counts":dict(counts),"lanes":summaries,"excluded":excluded,"results":results}
    args.output.write_text(json.dumps(out,indent=2)+"\n")
    print(json.dumps({"inventory":dict(counts),"lanes":summaries},indent=2))
    return int(any(not r["candidate_matches_chromium"] or r["candidate_matches_upstream"] is False for r in results))


if __name__=="__main__":
    raise SystemExit(main())
