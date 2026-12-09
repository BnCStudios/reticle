"""Inspect real HTML comment nodes using the exact pinned WPT parser inventory."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

from template_contents_wpt import (MARKER_NAME as TEMPLATE_MARKER, FRAGMENT_MARKER,
    DECLARATIVE_SHADOW, PIN, REVISION, ACTIVE, DENY, INERT_STARTS, NAMED_UNSAFE, START_TAG,
    OutsideProjection, chromium_identity, difference, digest, load_inventory, normalize,
    object_id, parse_pre, project_expected, split_fixture_fields)

HOLDOUTS = {
    "document-and-head-boundaries": "<!--leading--><html><!--before-head--><head><!--head--></head><!--before-body--><body><!--body--></body><!--after-body--></html><!--trailing-->",
    "whitespace-after-body": "<body>x</body> \n<!--still-in-html-->",
    "whitespace-after-html": "<body>x</body></html> \n<!--document-tail-->",
    "direct-html-end": "<body>x</html><!--direct-tail-->",
    "bogus-comment-remains-node": "<body>one<!nonsense>two",
    "missing-name-end-is-not-comment": "<body>one</>two",
    "same-parent-comment-separates-text": "<body>one<!--middle-->two",
    "table-comment-not-fostered": "<table><!--table--><tbody><tr><!--row--><td><!--cell-->x",
    "eof-start-dash": "<!---",
    "eof-dashes-pending": "<body><!--a-----",
    "eof-dashes-bang-pending": "<body><!--a--!",
    "eof-bogus-retains-dashes": "<body><!a--",
    "comment-carriage-return-crlf-and-null": "<body><!--a\rb\r\nc\x00d-->",
    "literal-entities-in-comment": "<body><!--&amp;&#x41;-->",
    "foreign-and-template-content": "<template><!--in-fragment--><svg><!--in-svg--></svg></template>",
    "legacy-frameset-document-boundaries": "<!--before--><frameset><!--inside--></frameset><!--after-frameset--></html><!--after-html-->",
}
COMMENT_MARKER = "unambiguous-wpt-comment-marker-"
COMMENT_START = re.compile(r"^(\| +)<!-- (.*)$")


def expected_rows(lines):
    rewritten, values = [], {}
    i, text_open = 0, False
    while i < len(lines):
        line = lines[i]
        i += 1
        if text_open:
            text_open = not line.endswith('"')
        elif m := COMMENT_START.fullmatch(line):
            body = m[2]
            while not body.endswith(" -->"):
                if i == len(lines):
                    raise ValueError("Unexpected EOF in multiline WPT comment")
                body += "\n" + lines[i]
                i += 1
            marker = f"{COMMENT_MARKER}{len(values)}"
            values[marker] = body[:-4]
            line = m[1] + "<" + marker + ">"
        elif line.startswith("| "):
            body = line[2:].lstrip(" ")
            if body.startswith('"'):
                text_open = len(body) == 1 or not body.endswith('"')
        rewritten.append(line)
    rows = project_expected(rewritten)
    for row in rows:
        if row["kind"] != "element" or row["value"] not in values:
            continue
        row.update(kind="comment", value=values[row["value"]], namespace=None)
    return rows


def normalize_diagnostic(rows):
    fixed = normalize([{**r, "kind": "text"} if r["kind"] == "comment" else r for r in rows])
    for original, row in zip(rows, fixed, strict=True):
        if original["kind"] == "comment":
            row["kind"] = "comment"
    return fixed


def chromium(exe, rows):
    payload = json.dumps([[r["id"], r["source"]] for r in rows], ensure_ascii=True).replace("<", "\\u003c")
    html = '''<!doctype html><meta charset=utf-8>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-comment-ref'">
<pre id="result"></pre><script nonce="comment-ref">
const input=''' + payload + ''';
const parser=new DOMParser();
document.getElementById("result").textContent=JSON.stringify(input.map(([id,source])=>{
  const doc=parser.parseFromString(source,"text/html"), rows=[], processing_instructions=[];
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
        processing_instructions.push({target:node.target,parent});
      }
    }
  };
  walk(doc,null);
  return {id,rows,processing_instructions};
}));
</script>'''
    result = {}
    # Keep local harness size bounded independently of upstream inventory.
    for start in range(0, len(rows), 100):
        batch = rows[start:start+100]
        batch_payload = json.dumps([[r["id"], r["source"]] for r in batch], ensure_ascii=True).replace("<", "\\u003c")
        with TemporaryDirectory(prefix="wpt-comment-doc-") as temp:
            root = Path(temp)
            page = root/"fixture.html"
            page.write_text(html.replace("const input=" + payload + ";",
                                        "const input=" + batch_payload + ";", 1), encoding="utf-8")
            run = subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
                                  "--no-first-run","--disable-sync",f"--user-data-dir={root/'profile'}",page.as_uri()],
                                 text=True,capture_output=True,timeout=45,check=True)
        observed = json.loads(parse_pre(run.stdout,"result"))
        if [r["id"] for r in observed] != [r["id"] for r in batch]:
            raise ValueError("Missing or reordered Chromium comment observations")
        result.update({r["id"]: {"rows":normalize_diagnostic(r["rows"]),
                                  "processing_instructions":r["processing_instructions"]}
                       for r in observed})
    return result


def native(binary, source):
    run = subprocess.run([str(binary.resolve())], input=source.encode(), capture_output=True, timeout=5, check=True)
    output = json.loads(run.stdout)
    if output.get("schema") != 1:
        raise ValueError("Unexpected native comment-observer schema")
    return {"error": output["parse_error"]} if "parse_error" in output else normalize_diagnostic(output["rows"])


def safely_enrolled(source):
    return not (DENY.search(source) or ACTIVE.search(source) or DECLARATIVE_SHADOW.search(source)
                or {m[1].lower() for m in START_TAG.finditer(source)} - (INERT_STARTS | {"qux"}))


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
            # Inventory all records whose committed expected tree serializes
            # a comment, as well as the named comment suite.
            family = Path(path).name == "comments01.dat"
            expected = f.get("document", b"").decode("utf-8")
            if not family and not any(COMMENT_START.match(line) for line in expected.split("\n")):
                continue
            raw=f["data"].removesuffix(b"\n")
            source=raw.decode("utf-8")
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
        observation=observations[row["id"]]
        browser=observation["rows"]
        expected=row.get("expected")
        results.append({**{k:row[k] for k in ("id","lane","source_sha256","git_blob") if k in row},
            **({"chromium_processing_instructions":observation["processing_instructions"]}
               if observation["processing_instructions"] else {}),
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


if __name__=="__main__":
    main()
