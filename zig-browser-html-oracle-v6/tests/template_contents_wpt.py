"""Audit inert HTML template DocumentFragment contents from pinned WPT."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "zig-browser-compliance-v5" / "standards"))
from wide_html import (ACTIVE, DENY, INERT_STARTS, NAMED_UNSAFE, PIN, REVISION, START_TAG,
    OutsideProjection, chromium_identity, difference, digest, load_inventory,
    object_id, split_fixture_fields, upstream_projection)
from run_wpt_tree import NS, normalize, parse_pre

TEMPLATE = re.compile(r"<template(?=[\s/>])", re.I | re.ASCII)
DECLARATIVE_SHADOW = re.compile(r"\bshadowroot(?:mode|delegatesfocus|serializable|clonable)\b", re.I | re.ASCII)
FRAGMENT_MARKER = re.compile(r"^(\| +)content$")
MARKER_NAME = "template-fragment-projection-marker"
HOLDOUTS = {
    "nested-template-preserves-outer-table-body-mode": "<template><tr></tr><template><col>drop</template><td>inner",
    "body-mode-ignores-stray-structure": "<body><template><em><tr ignored>text</tr></em></template>",
    "virtual-row-fosters-content": "<body><template><tr><div>fostered</div></tr></template>",
    "virtual-column-keeps-whitespace-and-columns": "<template><col> \t <col>drop</template>",
    "real-table-in-template-is-independent": "<template><table><tbody><tr><td>inside</table><p>after",
    "template-blocks-body-replacement": "<p><template><i>x</template><frameset>",
    "nested-content-preserves-source-attributes": "<template id=outer><template id=inner><strong lang=en>hello</strong>",
    "svg-template-is-not-html-template": "<svg><template><circle></circle></template></svg>",
    "head-template-does-not-consume-outside-body": "<head><template><div>fragment</template></head><body><p>live",
    "virtual-cell-ignores-unmatched-table-end": "<template><td>x</td></table><td>y",
}


def project_expected(lines):
    rewritten = []
    multiline = None
    for line in lines:
        if multiline:
            if line.endswith(multiline):
                multiline = None
        elif fragment := FRAGMENT_MARKER.fullmatch(line):
            line = f"{fragment[1]}<{MARKER_NAME}>"
        elif line.startswith("| "):
            node = line[2:].lstrip(" ")
            if node.startswith('"') and (len(node) == 1 or not node.endswith('"')):
                multiline = '"'
            elif node.startswith("<!-- ") and not node.endswith(" -->"):
                multiline = " -->"
        rewritten.append(line)
    expanded = upstream_projection(rewritten)
    rows, mapping = [], {}
    for i, node in enumerate(expanded):
        parent = mapping[node["parent"]] if node["parent"] is not None else None
        if node["kind"] == "element" and node["value"] == MARKER_NAME:
            if parent is None or rows[parent]["value"] != "template" or rows[parent]["namespace"] != NS[""]:
                raise ValueError("Template content marker has no HTML template parent")
            mapping[i] = parent
        else:
            mapping[i] = len(rows)
            rows.append({**node, "parent": parent})
    return rows


def chromium_templates(exe, rows):
    payload = json.dumps([[r["id"], r["source"]] for r in rows], ensure_ascii=True).replace("<", "\\u003c")
    html = '''<!doctype html><meta charset=utf-8>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-template-ref'">
<pre id="result"></pre><script nonce="template-ref">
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
      } else if(node.nodeType===3){
        rows.push({kind:"text",parent,value:node.data,namespace:null,attributes:[]});
      }
    }
  };
  walk(doc,null);
  return {id,rows};
}));
</script>'''
    with TemporaryDirectory(prefix="wpt-template-doc-") as temp:
        root=Path(temp)
        page=root/"fixture.html"
        page.write_text(html, encoding="utf-8")
        run=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
                            "--no-first-run","--disable-sync",f"--user-data-dir={root/'profile'}",page.as_uri()],
                           text=True,capture_output=True,timeout=45,check=True)
    results=json.loads(parse_pre(run.stdout,"result"))
    if [r["id"] for r in results] != [r["id"] for r in rows]:
        raise ValueError("Missing or reordered Chromium template observations")
    return {r["id"]: normalize(r["rows"]) for r in results}


def native(binary, source):
    run = subprocess.run([str(binary.resolve())], input=source.encode(), capture_output=True, timeout=5, check=True)
    output = json.loads(run.stdout)
    if output.get("schema") != 1:
        raise ValueError("Unexpected native template projection schema")
    return {"error": output["parse_error"]} if "parse_error" in output else normalize(output["rows"])


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for name in ("source","source-files","chromium","baseline","candidate","output"):
        ap.add_argument("--"+name,type=Path,required=True)
    args=ap.parse_args()
    exe, version, sha = chromium_identity(args.chromium, PIN)
    counts, eligible, excluded = Counter(), [], []
    for path, oid in load_inventory(args.source):
        blob=(args.source_files/path).read_bytes()
        if object_id(blob)!=oid:
            raise ValueError(f"Unexpected Git blob {path}")
        counts["verified_files"] += 1
        for i,f in enumerate(split_fixture_fields(blob),1):
            counts["records"] += 1
            raw=f["data"].removesuffix(b"\n")
            source=raw.decode("utf-8")
            if not TEMPLATE.search(source):
                continue
            row={"id":f"{Path(path).name}:{i:04d}","source_sha256":digest(raw),"git_blob":oid}
            if not {"data","document","errors"} <= f.keys():
                status="excluded_format"
            elif "document-fragment" in f:
                status="excluded_fragment"
            elif "script-on" in f or NAMED_UNSAFE.search(Path(path).name):
                status="excluded_script_or_unsafe"
            elif DENY.search(source) or ACTIVE.search(source) or DECLARATIVE_SHADOW.search(source):
                status="excluded_active_or_resource_markup"
            elif {m[1].lower() for m in START_TAG.finditer(source)} - INERT_STARTS:
                status="excluded_tag"
            else:
                try:
                    expected=project_expected(f["document"].decode("utf-8").split("\n"))
                except (OutsideProjection, ValueError):
                    status="excluded_upstream_projection"
                else:
                    eligible.append({**row,"expected":expected,"source":source})
                    continue
            excluded.append({**row,"status":status})
    holdouts=[{"id":name,"source":source,"source_sha256":digest(source.encode())}
              for name,source in HOLDOUTS.items()]
    for row in holdouts:
        source=row["source"]
        if DENY.search(source) or ACTIVE.search(source) or DECLARATIVE_SHADOW.search(source) or {m[1].lower() for m in START_TAG.finditer(source)} - INERT_STARTS:
            raise ValueError("Authored fixture outside inert grammar")
    observations=chromium_templates(exe,eligible+holdouts)
    results=[]
    for row in eligible+holdouts:
        prev=native(args.baseline,row["source"])
        new=native(args.candidate,row["source"])
        ref=observations[row["id"]]
        exp=row.get("expected")
        results.append({**{k:row[k] for k in ("id","source_sha256","git_blob") if k in row},
            "status":"compared","chromium_matches_upstream":None if exp is None else ref==exp,
            "baseline_matches_chromium":prev==ref,"candidate_matches_chromium":new==ref,
            "baseline_matches_upstream":None if exp is None else prev==exp,
            "candidate_matches_upstream":None if exp is None else new==exp,
            "candidate_chromium_first_difference":difference(ref,new),
            "candidate_upstream_first_difference":None if exp is None else difference(exp,new),
            "chromium_upstream_first_difference":None if exp is None else difference(exp,ref)})
    counts.update(template_records=len(eligible)+len(excluded), compared=len(eligible))
    counts.update(Counter(r["status"] for r in excluded))
    for key in ("chromium_matches_upstream","baseline_matches_chromium","candidate_matches_chromium",
                "baseline_matches_upstream","candidate_matches_upstream"):
        counts[key]=sum(r[key] is True for r in results if "git_blob" in r)
    counts["holdouts"]=len(holdouts)
    counts["baseline_holdouts_match_chromium"]=sum(r["baseline_matches_chromium"] for r in results if "git_blob" not in r)
    counts["candidate_holdouts_match_chromium"]=sum(r["candidate_matches_chromium"] for r in results if "git_blob" not in r)
    out={"schema":1,"revision":REVISION,"chromium":{"version":version,"sha256":sha},
         "counts":dict(counts),"excluded":excluded,"results":results}
    args.output.write_text(json.dumps(out,indent=2)+"\n")
    print(json.dumps(dict(counts),indent=2))
    return int(any(not r["candidate_matches_chromium"] or r["candidate_matches_upstream"] is False for r in results))


if __name__=="__main__":
    raise SystemExit(main())
