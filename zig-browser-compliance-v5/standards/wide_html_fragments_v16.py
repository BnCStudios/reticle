"""Compare the inert HTML fragment projection over the pinned WPT inventory."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from run_wpt_tree import NS, normalize, parse_pre
from wide_html import (
    ACTIVE, DENY, INERT_STARTS, NAMED_UNSAFE, PIN, PREFIX, REVISION, START_TAG,
    OutsideProjection, chromium_identity, difference, digest, load_inventory,
    object_id, read_blob, split_fixture_fields, upstream_projection,
)

CONTEXT = re.compile(r"(?:(svg|math) )?([A-Za-z][A-Za-z0-9-]{0,63})\Z")


def cases(git, source):
    rows = []
    files = []
    for path, oid in load_inventory(git):
        body = read_blob(git, source, None, path, oid)
        if body is None or object_id(body) != oid:
            raise ValueError(f"Missing or altered pinned fixture {path}")
        files.append({"path":path,"git_blob":oid,"sha256":digest(body)})
        for i, f in enumerate(split_fixture_fields(body),1):
            if "document-fragment" not in f:
                continue
            raw = f.get("data",b"").removesuffix(b"\n")
            context = f["document-fragment"].strip().decode("utf-8")
            r = {"id":f"{path.removeprefix(PREFIX)}:{i:04d}", "sha256":digest(raw),
                 "context":context,"git_blob":oid}
            if NAMED_UNSAFE.search(path.removeprefix(PREFIX)):
                r["status"] = "excluded_unsafe_file"
            elif not {"data","document","errors"} <= f.keys():
                r["status"] = "excluded_fixture_format"
            elif "script-on" in f:
                r["status"] = "excluded_script_mode"
            elif not (match := CONTEXT.fullmatch(context)):
                r["status"] = "excluded_unknown_context"
            elif match[1] is None and match[2] in {"script", "iframe", "object", "embed", "style", "noscript", "noembed", "noframes"}:
                r["status"] = "excluded_active_context"
            else:
                try:
                    text = raw.decode("utf-8")
                    tags = {m[1].lower() for m in START_TAG.finditer(text)}
                    if DENY.search(text) or ACTIVE.search(text):
                        r["status"] = "excluded_active_or_resource_markup"
                    elif not tags <= INERT_STARTS:
                        r["status"] = "excluded_unapproved_tag"
                    else:
                        r["expected"] = upstream_projection(f["document"].decode("utf-8").split("\n"))
                        r["raw"] = text
                        r["namespace"] = match[1] or "html"
                        r["local_name"] = match[2]
                except OutsideProjection:
                    r["status"] = "excluded_tree_projection"
                except (UnicodeDecodeError, ValueError):
                    r["status"] = "excluded_fixture_format"
            rows.append(r)
    if len(rows) != len({r["id"] for r in rows}):
        raise ValueError("Duplicate fragment identifiers")
    return files, rows


def chromium_fragments(chrome, eligible, *, include_template_contents=False):
    data = json.dumps([[r["id"],NS["" if r["namespace"]=="html" else r["namespace"]],r["local_name"],r["raw"]]
                       for r in eligible], ensure_ascii=True).replace("<","\\u003c")
    html = '''<!doctype html><meta charset=utf-8>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-reference'">
<pre id="result"></pre><script nonce="reference">const cases=''' + data + ''';
const doc = new DOMParser().parseFromString("<!doctype html>","text/html");
const results=cases.map(([id,ns,name,source])=>{
  const context=doc.createElementNS(ns,name);
  context.innerHTML=source;
  const rows=[];
  function walk(from,parent) {
    for(const node of from.childNodes) {
      if(node.nodeType===1) {
        const i=rows.length;
        rows.push({kind:"element",parent,value:node.localName,namespace:node.namespaceURI,attributes:
          [...node.attributes].map(a=>({namespace:a.namespaceURI,local_name:a.localName,value:a.value}))});
        walk(node,i);
      } else if(node.nodeType===3) {
        rows.push({kind:"text",parent,value:node.data,namespace:null,attributes:[]});
      }
    }
  }
  walk(context.content || context,null);
  return {id,rows};
});
document.getElementById("result").textContent=JSON.stringify(results);
</script>'''
    if include_template_contents:
        html = html.replace("walk(node,i);", "walk(node instanceof HTMLTemplateElement ? node.content : node,i);")
    with TemporaryDirectory(prefix="wpt-html-fragment-") as temp:
        root=Path(temp)
        page=root/"fixture.html"
        page.write_text(html,encoding="utf-8")
        p=subprocess.run([str(chrome),"--headless","--dump-dom","--disable-background-networking","--no-first-run",
                          "--disable-sync",f"--user-data-dir={root/'profile'}",page.as_uri()],
                         text=True,capture_output=True,timeout=45,check=True)
        result=json.loads(parse_pre(p.stdout,"result"))
    if [r["id"] for r in result] != [r["id"] for r in eligible]:
        raise ValueError("Missing or reordered Chromium fragment results")
    return {r["id"]:normalize(r["rows"]) for r in result}


def native_fragment(zig, r, *, include_template_contents=False):
    command = "snapshot-fragment-template-contents" if include_template_contents else "snapshot-fragment"
    p = subprocess.run([str(zig),command,r["namespace"],r["local_name"]],
                       input=r["raw"].encode("utf-8"),capture_output=True,timeout=5,check=True)
    out = json.loads(p.stdout)
    if out.get("schema") != 2:
        raise ValueError("Unexpected native fragment schema")
    return {"error":out["parse_error"]} if "parse_error" in out else normalize(out["nodes"])


def main():
    a = argparse.ArgumentParser(description=__doc__)
    for k in ("source", "source-files", "zig", "chromium", "output"):
        a.add_argument("--"+k,type=Path,required=True)
    a.add_argument("--allow-reference-splits", action="store_true",
                   help="Accept only unresolved cases with conflicting upstream and Chromium references, when Zig matches one.")
    a = a.parse_args()
    chrome,version,sha=chromium_identity(a.chromium,PIN)
    files,rows=cases(a.source.resolve(strict=True),a.source_files.resolve(strict=True))
    eligible=[r for r in rows if "raw" in r]
    if not eligible:
        raise ValueError("No eligible fragment cases")
    observed=chromium_fragments(chrome,eligible)
    results=[]
    for r in rows:
        result={k:r[k] for k in ("id","sha256","context","git_blob")}
        if "status" in r:
            results.append({**result,"status":r["status"]})
            continue
        native=native_fragment(a.zig.resolve(strict=True),r)
        expected=r["expected"]
        browser=observed[r["id"]]
        results.append({**result,"status":"compared",
                        "zig_native_error":native.get("error") if isinstance(native,dict) else None,
                        "chromium_matches_upstream":browser==expected,
                        "zig_matches_upstream":native==expected,
                        "zig_matches_chromium":native==browser,
                        "zig_chromium_first_difference":difference(browser,native),
                        "zig_upstream_first_difference":difference(expected,native),
                        "chromium_upstream_first_difference":difference(expected,browser)})
    counts={"fragment_records":len(rows),"eligible":len(eligible),
            "dispositions":dict(sorted(Counter(r["status"] for r in results).items())),
            **{k:sum(r.get(k) is True for r in results) for k in
               ("chromium_matches_upstream","zig_matches_upstream","zig_matches_chromium")}}
    agreement = [r for r in results if r.get("chromium_matches_upstream") is True]
    splits = [r["id"] for r in results if r.get("chromium_matches_upstream") is False]
    unresolved_splits = [r["id"] for r in results if r.get("chromium_matches_upstream") is False and
                         (r.get("zig_matches_chromium") is True or r.get("zig_matches_upstream") is True)]
    counts["reference_splits"] = len(splits)
    counts["unresolved_reference_splits"] = len(unresolved_splits)
    counts["zig_matches_neither_reference"] = sum(r["status"] == "compared" and not
        (r["zig_matches_chromium"] or r["zig_matches_upstream"]) for r in results)
    counts["references_agree"] = len(agreement)
    counts["zig_matches_agreeing_references"] = sum(r["zig_matches_chromium"] for r in agreement)
    contexts = {}
    for ctx in sorted({r["context"] for r in results}):
        matching_ctx = [r for r in results if r["context"] == ctx]
        contexts[ctx] = {"total":len(matching_ctx),
                         "compared":sum(r["status"] == "compared" for r in matching_ctx),
                         "zig_matches_chromium":sum(r.get("zig_matches_chromium") is True for r in matching_ctx)}
    report={"schema":1,"scope":"Element, text, parent, namespace, and sorted attributes of inert fragment contexts. Separate from document score. No executions of upstream scripts or resource markup; nested template contents are excluded.",
            "source_revision":REVISION,"chromium":{"version":version,"launcher_sha256":sha},"counts":counts,
            "contexts":contexts,"unresolved_reference_split_ids":unresolved_splits,
            "verified_files":files,"results":results}
    a.output.parent.mkdir(parents=True, exist_ok=True)
    staging = a.output.with_name(a.output.name + ".tmp")
    staging.write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n",encoding="utf-8")
    staging.replace(a.output)
    print(json.dumps(counts))
    if a.allow_reference_splits:
        return int(counts["zig_matches_neither_reference"] != 0 or
                   counts["zig_matches_agreeing_references"] != counts["references_agree"])
    return int(counts["zig_matches_chromium"]!=len(eligible) or counts["zig_matches_upstream"]!=len(eligible))


if __name__ == "__main__":
    raise SystemExit(main())
