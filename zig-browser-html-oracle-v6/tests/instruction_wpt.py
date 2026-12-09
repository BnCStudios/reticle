"""Audit inert processing-instruction token and tree semantics on the pinned WPT parser corpus."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

from template_contents_wpt import (DECLARATIVE_SHADOW, PIN, REVISION, ACTIVE, DENY, INERT_STARTS, NAMED_UNSAFE, START_TAG,
    OutsideProjection, chromium_identity, difference, digest, load_inventory, normalize,
    object_id, parse_pre, project_expected, split_fixture_fields)

from comment_wpt import expected_rows as expected_comment_rows

PI_START = re.compile(r"^(\| +)<\?(.*)$")
PI_MARKER = "unambiguous-wpt-pi-marker-"
HOLDOUTS = {
    "all-insertion-boundaries": "<?lead><html><?before_head><head><?in_head></head><?after_head><body>x<?in_body>y</body><?after_body></html><?doc_tail>",
    "pi-delimits-text": "<body>one<?a>two",
    "table-instruction-not-fostered": "<table><?table_payload><tbody><tr><?row><td><?cell>x",
    "nested-template-and-foreign": "<template><template><?nested></template><svg><?foreign></svg></template>",
    "raw-text-area-keeps-literal-pi": "<textarea><?literally></textarea><title><?title_literal></title>",
    "malformed-and-reserved-are-bogus-comments": "<body><?$bad a><?XML><?xMl-StYlEsHeEt>",
    "target-follows-case-and-identifier": "<body><?_Case-A2 x>",
    "question-dash-data-and-line-normalization": "<body><?target  a??b\rc\r\nd??>",
    "eof-valid-instruction-is-dropped": "<body>a<?head data?",
    "eof-invalid-instruction-is-bogus-comment": "<body>a<?bad:target data?",
    "eof-open-instruction-is-dropped": "<body>a<?",
    "nul-in-data-normalizes-to-replacement": "<body><?data x\x00y>",
}

def expected_rows(lines):
    rewritten, instructions = [], {}
    i, delimiter = 0, None
    while i < len(lines):
        line = lines[i]
        i += 1
        if delimiter:
            if line.endswith(delimiter):
                delimiter = None
        elif m := PI_START.fullmatch(line):
            body = m[2]
            while not body.endswith("?>"):
                if i == len(lines):
                    raise ValueError("Unexpected EOF in serialized WPT processing instruction")
                body += "\n" + lines[i]
                i += 1
            target, space, data = body[:-2].partition(" ")
            if not space or not target:
                raise ValueError("Malformed WPT processing instruction")
            name = f"{PI_MARKER}{len(instructions)}"
            instructions[name] = (target, data)
            line = m[1] + "<" + name + ">"
        elif line.startswith("| "):
            body = line[2:].lstrip(" ")
            if body.startswith('"') and (len(body) == 1 or not body.endswith('"')):
                delimiter = '"'
            elif body.startswith("<!-- ") and not body.endswith(" -->"):
                delimiter = " -->"
        rewritten.append(line)
    rows=expected_comment_rows(rewritten)
    for row in rows:
        if row["kind"]=="element" and row["value"] in instructions:
            target,data=instructions[row["value"]]
            row.update(kind="processing_instruction",value=data,namespace=None,processing_target=target)
    return rows


def normalize_diagnostic(rows):
    fixed = normalize([{**r, "kind": "text"} if r["kind"] in {"comment","processing_instruction"} else r for r in rows])
    for original, row in zip(rows, fixed, strict=True):
        if original["kind"] != row["kind"]:
            row["kind"] = original["kind"]
        if original["kind"] == "processing_instruction":
            row["processing_target"] = original["processing_target"]
    return fixed


def chromium(exe, rows):
    payload = json.dumps([[r["id"], r["source"]] for r in rows], ensure_ascii=True).replace("<", "\\u003c")
    html = '''<!doctype html><meta charset=utf-8>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-instruction-ref'">
<pre id="result"></pre><script nonce="instruction-ref">
const input=''' + payload + ''';
const parser=new DOMParser();
document.getElementById("result").textContent=JSON.stringify(input.map(([id,source])=>{
  const doc=parser.parseFromString(source,"text/html"), rows=[];
  const walk=(from,parent)=>{
    for(const node of from.childNodes){
      if(node.nodeType===1){
        const i=rows.length;
        rows.push({kind:"element",parent,value:node.localName,namespace:node.namespaceURI,attributes:
          [...node.attributes].map(a=>({namespace:a.namespaceURI,local_name:a.localName,value:a.value}))});
        walk(node instanceof HTMLTemplateElement ? node.content : node,i);
      } else if(node.nodeType===3 || node.nodeType===8){
        rows.push({kind:node.nodeType===8?"comment":"text",parent,value:node.data,namespace:null,attributes:[]});
      } else if(node.nodeType===7){
        rows.push({kind:"processing_instruction",parent,value:node.data,namespace:null,attributes:[],processing_target:node.target});
      }
    }
  };
  walk(doc,null);
  return {id,rows};
}));
</script>'''
    result = {}
    # Keep local harness size bounded independently of upstream inventory.
    for start in range(0, len(rows), 100):
        batch = rows[start:start+100]
        batch_payload = json.dumps([[r["id"], r["source"]] for r in batch], ensure_ascii=True).replace("<", "\\u003c")
        with TemporaryDirectory(prefix="wpt-instruction-doc-") as temp:
            root = Path(temp)
            page = root/"fixture.html"
            page.write_text(html.replace("const input=" + payload + ";",
                                        "const input=" + batch_payload + ";", 1), encoding="utf-8")
            run = subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
                                  "--no-first-run","--disable-sync",f"--user-data-dir={root/'profile'}",page.as_uri()],
                                 text=True,capture_output=True,timeout=45,check=True)
        observed = json.loads(parse_pre(run.stdout,"result"))
        if [r["id"] for r in observed] != [r["id"] for r in batch]:
            raise ValueError("Missing or reordered Chromium instruction observations")
        result.update({r["id"]: normalize_diagnostic(r["rows"]) for r in observed})
    return result


def native(binary, source):
    run = subprocess.run([str(binary.resolve())], input=source.encode(), capture_output=True, timeout=5, check=True)
    output = json.loads(run.stdout)
    if output.get("schema") != 1:
        raise ValueError("Unexpected native instruction-observer schema")
    return {"error": output["parse_error"]} if "parse_error" in output else normalize_diagnostic(output["rows"])


def safely_enrolled(source):
    # Only an attribute-free noscript start is added to the old safe grammar;
    # DOMParser parses it with scripting disabled and cannot run scripts.
    closed = re.sub(r"<noscript[ \t\n\r\f]*>", "<span>", source, flags=re.I)
    return not (DENY.search(closed) or ACTIVE.search(closed) or DECLARATIVE_SHADOW.search(closed)
                or {m[1].lower() for m in START_TAG.finditer(closed)} - INERT_STARTS)


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for name in ("source","source-files","chromium","baseline","candidate","output"):
        ap.add_argument("--"+name,type=Path,required=True)
    args=ap.parse_args()
    exe, version, sha = chromium_identity(args.chromium, PIN)
    counts, rows, excluded = Counter(), [], []
    for path, oid in load_inventory(args.source):
        blob=(args.source_files/path).read_bytes()
        if object_id(blob)!=oid:
            raise ValueError(f"Unexpected Git blob {path}")
        counts["verified_files"] += 1
        for i,f in enumerate(split_fixture_fields(blob),1):
            counts["records"] += 1
            family = Path(path).name == "processing-instructions.dat"
            expected = f.get("document", b"").decode("utf-8")
            raw=f["data"].removesuffix(b"\n")
            source=raw.decode("utf-8")
            if not family and "<?" not in source:
                continue
            row={"id":f"{Path(path).name}:{i:04d}","source_sha256":digest(raw),"git_blob":oid,
                 "lane": "family" if family else "broad"}
            if "document-fragment" in f:
                status="excluded_fragment"
            elif "script-on" in f or NAMED_UNSAFE.search(Path(path).name):
                status="excluded_script_or_unsafe"
            elif not safely_enrolled(source):
                status="excluded_resource_or_tag_grammar"
            else:
                try:
                    expected_tree=expected_rows(expected.split("\n"))
                except (OutsideProjection, ValueError):
                    status="excluded_upstream_projection"
                else:
                    rows.append({**row,"expected":expected_tree,"source":source})
                    continue
            excluded.append({**row,"status":status})
    for name,source in HOLDOUTS.items():
        assert safely_enrolled(source), name
        rows.append({"id":name,"source":source,"source_sha256":digest(source.encode()),"lane":"holdout"})
    observations=chromium(exe,rows)
    results=[]
    for row in rows:
        previous=native(args.baseline,row["source"])
        candidate=native(args.candidate,row["source"])
        browser=observations[row["id"]]
        expected=row.get("expected")
        results.append({**{k:row[k] for k in ("id","lane","source_sha256","git_blob") if k in row},
            "status":"compared","chromium_matches_upstream":None if expected is None else browser==expected,
            "baseline_matches_chromium":previous==browser,"candidate_matches_chromium":candidate==browser,
            "candidate_matches_upstream":None if expected is None else candidate==expected,
            "candidate_chromium_first_difference":difference(browser,candidate),
            "candidate_upstream_first_difference":None if expected is None else difference(expected,candidate)})
    counts["identified_pinned_records"]=len(excluded)+sum("git_blob" in r for r in results)
    counts.update(Counter(r["status"] for r in excluded))
    summaries={}
    for lane in ("family","broad","holdout"):
        picked=[r for r in results if r["lane"]==lane]
        summaries[lane]={"compared":len(picked),**{k:sum(r[k] is True for r in picked) for k in
            ("baseline_matches_chromium","candidate_matches_chromium","chromium_matches_upstream","candidate_matches_upstream")}}
    out={"schema":1,"revision":REVISION,"chromium":{"version":version,"sha256":sha},
         "counts":dict(counts),"lanes":summaries,"excluded":excluded,"results":results}
    args.output.write_text(json.dumps(out,indent=2)+"\n")
    print(json.dumps({"inventory":dict(counts),"lanes":summaries},indent=2))
    return int(any(not r["candidate_matches_chromium"] or r["candidate_matches_upstream"] is False for r in results))


if __name__=="__main__":
    raise SystemExit(main())
