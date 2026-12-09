"""Audit inert DOCTYPE metadata, placement, and compatibility mode on pinned WPT."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from instruction_wpt import expected_rows, normalize_diagnostic
from template_contents_wpt import (ACTIVE, DENY, DECLARATIVE_SHADOW, INERT_STARTS, NAMED_UNSAFE,
    PIN, REVISION, START_TAG, OutsideProjection, chromium_identity, difference, digest,
    load_inventory, object_id, parse_pre, split_fixture_fields)
from run_wpt_tree import native_reference

DOCTYPE = re.compile(r"<!doctype[^>]*(?:>|$)", re.ASCII | re.I)
WPT_DOCTYPE = re.compile(r"^\| <!DOCTYPE (.*)>$")
LEADING_MISC = re.compile(r"^(?:[\t\n\r\f ]|<!--(?:(?!-->).)*-->)*$", re.S)
HOLDOUTS = {
    "standards-paragraph-closes-before-table": ("<!DOCTYPE html><p>x<table><tr><td>cell", "standards"),
    "missing-doctype-paragraph-retains-table": ("<p>x<table><tr><td>cell", "quirks"),
    "name-missing": ("<!doctype><p>x<table><tr><td>cell", "quirks"),
    "first-doctype-only": ("<!--before--><?meta><!DOCTYPE html><!DOCTYPE other><!--after--><p>x", "standards"),
    "after-root-doctype-ignored": ("<html><!DOCTYPE html><p>x", "quirks"),
    "html-name-missing-whitespace": ("<!DOCTYPEhtml><p>x", "standards"),
    "casefold-public-standards": ("<!doctype HTML PUBLIC'-//W3C//DTD HTML 4.01//EN''example.dtd'>", "standards"),
    "almost-standards-xhtml": ("<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.0 Transitional//EN' 'example.dtd'><p>x<table>", "limited_quirks"),
    "almost-standards-html401-system": ("<!DOCTYPE html PUBLIC '-//W3C//DTD HTML 4.01 Transitional//EN' 'example.dtd'>", "limited_quirks"),
    "html401-empty-system": ("<!DOCTYPE html PUBLIC '-//W3C//DTD HTML 4.01 Transitional//EN' ''><p>x<table>", "quirks"),
    "html401-missing-system": ("<!DOCTYPE html PUBLIC '-//W3C//DTD HTML 4.01 Transitional//EN'>", "quirks"),
    "exact-vendor-lookalike-is-not-quirks": ("<!DOCTYPE html PUBLIC '-//IETF//DTD HTMLother'><p>x<table>", "standards"),
    "older-vendor-exact-prefix": ("<!DOCTYPE html PUBLIC \"-//O\x27Reilly and Associates//DTD HTML 2.0//EN\"><p>x<table>", "quirks"),
    "exact-public-quirk-prefix-sq": ("<!DOCTYPE html PUBLIC '-//SQ//DTD HTML 2.0 HoTMetaL + extensions//EN'><p>x<table>", "quirks"),
    "exact-special-system-id": ("<!DOCTYPE html SYSTEM 'http://www.ibm.com/data/dtd/v11/ibmxhtml1-transitional.dtd'>", "quirks"),
    "quoted-public-abrupt-delimiter": ("<!DOCTYPE html PUBLIC 'literal>visible", "quirks"),
    "quoted-system-eof": ("<!DOCTYPE html SYSTEM 'literal", "quirks"),
    "quoted-system-closed-then-eof": ("<!DOCTYPE html SYSTEM 'literal'", "quirks"),
    "bogus-after-complete-system-keeps-mode": ("<!DOCTYPE html SYSTEM 'literal' bogus>", "standards"),
    "doctype-null-normalization": ("<!DOCTYPE H\x00TML PUBLIC 'a\x00b' 'c\x00d'>", "quirks"),
}


def wpt_doctype(expected):
    found = [m for line in expected.split("\n") if (m := WPT_DOCTYPE.fullmatch(line))]
    if not found:
        return None
    if len(found) != 1:
        raise ValueError("Unexpected multiple root doctypes in upstream serialization")
    tail = found[0][1]
    found_name = re.match(r"^([^\s]*)(?: (.*))?$", tail)
    if not found_name:
        raise ValueError("Unreadable serialized doctype name")
    name, ids = found_name.groups()
    public_id = system_id = ""
    if ids:
        if not ids.startswith('"') or not ids.endswith('"') or '" "' not in ids:
            raise ValueError("Unreadable public/system IDs in upstream serialization")
        public_id, system_id = ids[1:-1].rsplit('" "', 1)
    return {"name": name, "public_id": public_id, "system_id": system_id}


def safe(source):
    # Only the leading declaration's bytes are exempted from generic URL
    # rejection: HTML DOCTYPE IDs are inert strings, not reference fetches.
    # Validate every tag and all remaining text under the established grammar.
    first = DOCTYPE.search(source)
    rest = source
    if first is not None and LEADING_MISC.fullmatch(source[:first.start()]):
        declaration = first[0]
        if "<" not in declaration[1:]:
            rest = source[:first.start()] + source[first.end():]
    return not (DENY.search(rest) or ACTIVE.search(rest) or DECLARATIVE_SHADOW.search(rest)
                or {m[1].lower() for m in START_TAG.finditer(rest)} - INERT_STARTS)


def chromium(exe, batch):
    payload = json.dumps([[r["id"], r["source"]] for r in batch], ensure_ascii=True).replace("<", "\\u003c")
    html = '''<!doctype html><meta charset=utf-8>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-doctype-reference'">
<pre id="result"></pre><script nonce="doctype-reference">
const input='''+payload+''', parser=new DOMParser();
document.getElementById("result").textContent=JSON.stringify(input.map(([id,source])=>{
  const doc=parser.parseFromString(source,"text/html"), rows=[];
  let doctype=null;
  const walk=(from,parent)=>{
    for(const node of from.childNodes){
      if(node.nodeType===10){
        doctype={name:node.name,public_id:node.publicId,system_id:node.systemId,
                 preceding_metadata:rows.length};
      } else if(node.nodeType===1){
        const i=rows.length;
        rows.push({kind:"element",parent,value:node.localName,namespace:node.namespaceURI,attributes:
          [...node.attributes].map(a=>({namespace:a.namespaceURI,local_name:a.localName,value:a.value}))});
        walk(node instanceof HTMLTemplateElement ? node.content : node,i);
      } else if(node.nodeType===3 || node.nodeType===8 || node.nodeType===7) {
        const kind=node.nodeType===3?"text":node.nodeType===8?"comment":"processing_instruction";
        rows.push({kind,parent,value:node.data,namespace:null,attributes:[],
          ...(node.nodeType===7?{processing_target:node.target}:{})});
      }
    }
  };
  walk(doc,null);
  return {id,rows,doctype,compat:doc.compatMode};
}));
</script>'''
    with TemporaryDirectory(prefix="wpt-doctype-doc-") as temp:
        root=Path(temp)
        page=root/"fixture.html"
        page.write_text(html,encoding="utf-8")
        run=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
                            "--no-first-run","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND",
                            f"--user-data-dir={root/'profile'}",page.as_uri()],
                           text=True,capture_output=True,timeout=45,check=True)
    observed=json.loads(parse_pre(run.stdout,"result"))
    if [v["id"] for v in observed] != [r["id"] for r in batch]:
        raise ValueError("Missing or reordered Chromium doctype observations")
    return {r["id"]:{**r,"rows":normalize_diagnostic(r["rows"])} for r in observed}


def mode_geometry(exe):
    """Discriminate Chromium standards and limited-quirks beyond compatMode."""
    declarations = {
        "standards": "<!doctype html>",
        "limited_quirks": '<!doctype html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "inert.dtd">',
        "quirks": '<!doctype html PUBLIC "-//W3C//DTD HTML 4.01 Transitional//EN">',
    }
    # Entirely authored fixture; its canvas is a local replaced element,
    # and no captured or upstream scripts/styles are executed.
    fixture = '''<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-probe'; style-src 'nonce-probe'">
<style nonce="probe">table{border-collapse:collapse}td{padding:0;font:16px/24px Arial}canvas{display:inline;vertical-align:baseline}</style>
<table><tr><td><canvas width=8 height=10></canvas></td></tr></table>
<pre id="out"></pre><script nonce="probe">
document.querySelector('#out').textContent=JSON.stringify({
  compat:document.compatMode, cell_height:document.querySelector('td').getBoundingClientRect().height,
  canvas_height:document.querySelector('canvas').getBoundingClientRect().height});
</script>'''
    observed={}
    for mode,declaration in declarations.items():
        with TemporaryDirectory(prefix="doctype-geometry-") as temp:
            root=Path(temp)
            page=root/"probe.html"
            page.write_text(declaration+fixture,encoding="utf-8")
            run=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
                                "--no-first-run","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND",
                                f"--user-data-dir={root/'profile'}",page.as_uri()],
                               text=True,capture_output=True,timeout=45,check=True)
            observed[mode]=json.loads(parse_pre(run.stdout,"out"))
    return observed


def native(binary, source):
    run=subprocess.run([str(binary.resolve())],input=source.encode(),capture_output=True,timeout=5,check=True)
    decoded=json.loads(run.stdout)
    if decoded.get("schema") != 1 or "observation" not in decoded:
        raise ValueError("Unexpected native doctype observer result")
    seen=decoded["observation"]
    return {**seen,"rows":normalize_diagnostic(seen["rows"]),
            "compat":"BackCompat" if seen["mode"]=="quirks" else "CSS1Compat"}


def old_tree_projection(rows):
    result,mapping=[],{}
    for i,row in enumerate(rows):
        p=row["parent"]
        if row["kind"] not in {"element","text"} or (p is not None and p not in mapping):
            continue
        projected={**row,"parent":mapping[p] if p is not None else None}
        mapping[i]=len(result)
        result.append(projected)
        if row["kind"]=="element" and row["value"]=="template" and row["namespace"]=="http://www.w3.org/1999/xhtml":
            del mapping[i]  # Earlier native projection omits content.
    return result


def ids(doctype):
    return None if doctype is None else {k:doctype[k] for k in ("name","public_id","system_id")}


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for name in ("source","source-files","chromium","baseline","candidate","output"):
        ap.add_argument("--"+name,type=Path,required=True)
    args=ap.parse_args()
    exe,version,sha=chromium_identity(args.chromium,PIN)
    counts,eligible,excluded=Counter(),[],[]
    for path,oid in load_inventory(args.source):
        blob=(args.source_files/path).read_bytes()
        if object_id(blob)!=oid:
            raise ValueError(f"Unexpected Git blob {path}")
        counts["verified_files"]+=1
        for i,f in enumerate(split_fixture_fields(blob),1):
            counts["records"]+=1
            raw=f["data"].removesuffix(b"\n")
            source=raw.decode()
            family=Path(path).name=="doctype01.dat"
            if not family and not DOCTYPE.search(source):
                continue
            row={"id":f"{Path(path).name}:{i:04d}","source_sha256":digest(raw),"git_blob":oid,
                 "lane":"family" if family else "broad"}
            if "document-fragment" in f:
                status="excluded_fragment"
            elif "script-on" in f or NAMED_UNSAFE.search(Path(path).name):
                status="excluded_script_or_unsafe"
            elif not safe(source):
                status="excluded_active_or_tag_grammar"
            else:
                try:
                    raw_expected=f["document"].decode()
                    expect_type=wpt_doctype(raw_expected)
                    expect_tree=expected_rows(raw_expected.split("\n"))
                except (OutsideProjection,ValueError):
                    status="excluded_upstream_projection"
                else:
                    eligible.append({**row,"source":source,"expected_doctype":expect_type,
                                     "expected_rows":expect_tree})
                    continue
            excluded.append({**row,"status":status})
    for name,(source,mode) in HOLDOUTS.items():
        if not safe(source):
            raise ValueError(name)
        eligible.append({"id":name,"source":source,"source_sha256":digest(source.encode()),
                         "lane":"holdout","expected_mode":mode})
    observations={}
    for i in range(0,len(eligible),100):
        observations.update(chromium(exe,eligible[i:i+100]))
    results=[]
    for r in eligible:
        browser=observations[r["id"]]
        candidate=native(args.candidate,r["source"])
        prev=native_reference(args.baseline.resolve(),r["source"])
        expected=r.get("expected_rows")
        btype=browser["doctype"]
        ctype=candidate["doctype"]
        bproject=old_tree_projection(browser["rows"])
        cproject=old_tree_projection(candidate["rows"])
        row={k:r[k] for k in ("id","lane","source_sha256","git_blob","expected_mode") if k in r}
        results.append({**row,"status":"compared","reference_doctype":btype,"native_doctype":ctype,
                        "compatibility_mode":candidate["mode"],"reference_compat_mode":browser["compat"],
                        "native_matches_chromium_doctype":btype==(
                            None if ctype is None else {k:v for k,v in ctype.items() if k!="force_quirks"}),
                        "native_matches_chromium_compat":candidate["compat"]==browser["compat"],
                        "native_matches_expected_mode":None if "expected_mode" not in r else candidate["mode"]==r["expected_mode"],
                        "native_matches_upstream_doctype":None if expected is None else ids(ctype)==r["expected_doctype"],
                        "chromium_matches_upstream_doctype":None if expected is None else ids(btype)==r["expected_doctype"],
                        "native_matches_chromium_tree":candidate["rows"]==browser["rows"],
                        "native_matches_upstream_tree":None if expected is None else candidate["rows"]==expected,
                        "chromium_matches_upstream_tree":None if expected is None else browser["rows"]==expected,
                        "baseline_matches_chromium_element_text":prev==bproject,
                        "native_matches_chromium_element_text":cproject==bproject,
                        "native_chromium_first_difference":difference(browser["rows"],candidate["rows"]),
                        "native_upstream_first_difference":None if expected is None else difference(expected,candidate["rows"]),
                        "chromium_upstream_first_difference":None if expected is None else difference(expected,browser["rows"])})
    counts["identified_pinned_records"]=len(excluded)+sum("git_blob" in r for r in results)
    counts.update(Counter(r["status"] for r in excluded))
    summaries={}
    for lane in ("family","broad","holdout"):
        picked=[r for r in results if r["lane"]==lane]
        summaries[lane]={"compared":len(picked),**{k:sum(r[k] is True for r in picked)
                         for k in picked[0] if "_matches_" in k}}
    counts["tree_reference_splits"]=sum(r["chromium_matches_upstream_tree"] is False for r in results)
    counts["tree_agreement_misses"]=sum(r["chromium_matches_upstream_tree"] is True and
                                        not r["native_matches_chromium_tree"] for r in results)
    counts["tree_matches_neither"]=sum(r["chromium_matches_upstream_tree"] is not None and
                                      not (r["native_matches_chromium_tree"] or r["native_matches_upstream_tree"])
                                      for r in results)
    geometries=mode_geometry(exe)
    if not (geometries["standards"] == {"compat":"CSS1Compat","cell_height":24,"canvas_height":10} and
            geometries["limited_quirks"] == {"compat":"CSS1Compat","cell_height":10,"canvas_height":10} and
            geometries["quirks"] == {"compat":"BackCompat","cell_height":10,"canvas_height":10}):
        raise ValueError(f"Unexpected authored Chromium compatibility geometries: {geometries}")
    out={"schema":1,"revision":REVISION,"chromium":{"version":version,"sha256":sha},
         "reference_mode_geometry":geometries,"counts":dict(counts),"lanes":summaries,
         "excluded":excluded,"results":results}
    args.output.write_text(json.dumps(out,indent=2)+"\n")
    print(json.dumps({"inventory":dict(counts),"lanes":summaries},indent=2))
    return int(counts["tree_agreement_misses"] != 0 or counts["tree_matches_neither"] != 0 or
               any(not r["native_matches_chromium_doctype"] or not r["native_matches_chromium_compat"] or
                   r["native_matches_expected_mode"] is False or r["native_matches_upstream_doctype"] is False or
                   (r["lane"]=="holdout" and not r["native_matches_chromium_tree"]) for r in results))


if __name__=="__main__":
    raise SystemExit(main())
