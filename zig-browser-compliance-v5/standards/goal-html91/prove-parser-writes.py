#!/usr/bin/env python3
"""Pinned parser-script replay; run the two audited originals only."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright
from wide_html import digest, load_inventory, object_id, split_fixture_fields, upstream_projection
from run_wpt_tree import normalize

PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CHROME_HASH = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
ORIGINALS = frozenset({
    "f8ccb00b13f9eedddcdf66282edc4a695870f90ed2c219051d0e04954b7c8e84",
    "2036516f9dfe59231b1f26db974fbc7a99f84f3d11c796b802b2ed06e9396b57",
})
POLICY = "default-src 'none'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none'"
JS = """() => {
  const rows=[];
  function walk(container, parent) {
    for (const n of container.childNodes) {
      if (n.nodeType === 1) {
        const index = rows.length;
        rows.push({kind:"element", parent, value:n.localName, namespace:n.namespaceURI, attributes:[...n.attributes].map(a=>({namespace:a.namespaceURI,local_name:a.localName,value:a.value}))});
        walk(n.namespaceURI === "http://www.w3.org/1999/xhtml" && n.localName === "template" ? n.content : n,index);
      } else if (n.nodeType === 3) rows.push({kind:"text",parent,value:n.data,namespace:null,attributes:[]});
    }
  }
  walk(document,null);
  return rows;
}"""

def canonical(value):
    return digest(json.dumps(value,ensure_ascii=True,sort_keys=True,separators=(",",":")).encode())

def observed_native(binary, raw, mode="snapshot-parser-writes"):
    out=subprocess.run([str(binary),mode],input=raw,capture_output=True,check=True,timeout=10)
    result=json.loads(out.stdout)
    if "parse_error" in result:
        return result
    rows=[r for r in result["observation"]["rows"] if r["kind"] in ("element","text")]
    # Cases exercising comments belong to a diagnostic projection with parent
    # index remapping; this lane uses only element and text rows.
    assert len(rows)==len(result["observation"]["rows"])
    return normalize(rows)

def ascii_html(source):
    return source.encode("utf-8")

controls = {
    "single-insertion-open-across-source": ascii_html("""<!doctype html><p>A<script>document.write("<strong>ok")</script> tail</strong> end"""),
    "split-entity": ascii_html("""<!doctype html><p><script>document.write("&am")</script>p;done"""),
    "multiple-arguments": ascii_html("""<!doctype html><p><script>document.write("a","b","<i>c</i>");document.writeln("d","e")</script>f"""),
    "head-script-starts-body": ascii_html("""<!doctype html><head><script>document.write("<p>written")</script><title>title</title><p>source"""),
    "non-ascii-text": ascii_html("""<!doctype html><p><script>document.write("☁","é")</script>tail"""),
    "nested-open-element": ascii_html("""<!doctype html><p><script>document.write("<script>document.write('<i>child')</scr"+"ipt>")</script>tail</i>"""),
    "nested-then-tail": ascii_html("""<!doctype html><p><script>document.write("<script>document.write('child')</scr"+"ipt>");document.write("tail")</script>done"""),
    "separate-inline-scripts": ascii_html("""<!doctype html><p><script>document.write('one')</script> then <script>document.write('two')</script>done"""),
    "empty-script": ascii_html("""<!doctype html><p><script></script>end"""),
    "template-script-is-inert": ascii_html("""<!doctype html><p><template><script>document.write("bad text")</script></template>visible"""),
    "not-executed-at-eof": ascii_html("""<!doctype html><p><script>document.write("never")"""),
    "table-insertion-mode": ascii_html("""<!doctype html><table><script>document.write('<tr><td>cell')</script>tail</td></tr></table>"""),
    "textarea-rcdata-continues": ascii_html("""<!doctype html><script>document.write('<textarea>&am')</script>p;tail</textarea>"""),
    "partial-tag-from-two-writes": ascii_html("""<!doctype html><p><script>document.write("<b");document.write(">OK")</script>end</b>"""),
    "writeln-empty": ascii_html("""<!doctype html><pre><script>document.writeln()</script>tail"""),
    "escaped-html-string": ascii_html(r"""<!doctype html><p><script>document.write("\x3cem>hello\x3c/em>")</script>tail"""),
    "skipped-host-call": ascii_html("""<!doctype html><p><script>if (false) document.unavailable(); document.write('worked')</script>done"""),
}
negative = {
    "external-script": (b"<script src='/unavailable'></script>", "UnsupportedParserScriptAttributes"),
    "module-script": (b"<script type='module'>document.write('x')</script>", "UnsupportedParserScriptAttributes"),
    "unsupported-foreign-script": (b"<svg><script>document.write('x')</script></svg>", "UnsupportedParserScript"),
    "unknown-host-after-staged-write": (b"<script>document.write('no partial tree');document.open()</script>", "HostRejected"),
    "scope-sharing-cannot-be-emulated": (b"""<script>var x='early';document.write("<script>document.write(x)</scr"+"ipt>");x='late';</script>""", "UnsupportedParserScriptEffects"),
    "object-heap-not-shared": (b"<script>{let obj={};document.write('text')}</script>", "UnsupportedParserScriptEffects"),
    "numeric-coercion-not-admitted": (b"<script>document.write(42)</script>", "HostRejected"),
    "attempt-to-write-unpaired-surrogate": (br"<script>document.write('\uD800')</script>", "HostRejected"),
    "script-count-budget": (b"<script></script>"*9, "ParserScriptLimit"),
}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("wpt","git","ledger","base","candidate","chromium","output"):
        p.add_argument("--"+name,type=Path,required=True)
    a=p.parse_args()
    ledger_bytes=a.ledger.read_bytes()
    ledger=json.loads(ledger_bytes)
    assert ledger["revision"]==PIN and ledger["current_verified"]==1950
    assert digest(a.chromium.read_bytes())==CHROME_HASH
    cases={}
    for path,blob in load_inventory(a.git):
        body=(a.wpt / path).read_bytes()
        assert object_id(body)==blob
        for number, fields in enumerate(split_fixture_fields(body),1):
            key=f"{Path(path).name}:{number:04d}"
            raw=fields["data"].removesuffix(b"\n")
            cases[key]=(raw,fields,blob)
    originals=[]
    for key, row in ledger["uncredited_by_id"].items():
        if row["source_sha256"] not in ORIGINALS:
            continue
        raw, fields, blob=cases[key]
        assert digest(raw)==row["source_sha256"] and "script-on" in fields
        expected=upstream_projection(fields["document"].decode("utf-8").split("\n"))
        originals.append((key,raw,expected,blob))
    assert len(originals)==2 and {digest(x[1]) for x in originals}==ORIGINALS
    results=[]
    with sync_playwright() as pw:
        chrome=pw.chromium.launch(executable_path=str(a.chromium),headless=True,
            chromium_sandbox=True,args=["--disable-background-networking","--disable-sync","--no-first-run"])
        try:
            version=chrome.version
            for key, raw, expected, blob in originals+[(k,v,None,None) for k,v in controls.items()]:
                context = chrome.new_context(service_workers="block")
                site=context.new_page()
                errors=[]
                requests=[]
                site.on("pageerror", lambda exc: errors.append(str(exc)))
                def route(request):
                    url=request.request.url
                    requests.append(url)
                    if url!="http://127.0.0.1:31991/parser.html":
                        request.abort()
                    else:
                        request.fulfill(status=200,headers={"content-type":"text/html; charset=utf-8","content-security-policy":POLICY},body=raw)
                context.route("**/*",route)
                try:
                    site.goto("http://127.0.0.1:31991/parser.html",wait_until="load",timeout=5000)
                    chromium=normalize(site.evaluate(JS))
                finally:
                    context.close()
                assert requests==["http://127.0.0.1:31991/parser.html"] and not errors, (key,requests,errors)
                actual=observed_native(a.candidate,raw)
                if key in controls:
                    expected=chromium
                results.append({"id":key,"original":key not in controls,"source_sha256":digest(raw),"git_blob":blob,
                      "chromium_tree_sha256":canonical(chromium),"zig_tree_sha256":canonical(actual),"wpt_tree_sha256":canonical(expected) if key not in controls else None,
                      "matched":actual==chromium==expected,"baseline_inert_matches":observed_native(a.base,raw,"snapshot-parse-scripting-enabled")==expected,
                      **({"difference":{"native":actual,"chromium":chromium,"expected":expected}} if actual!=chromium or actual!=expected else {})})
        finally:
            chrome.close()
    refused={}
    for key,(raw,error) in negative.items():
        actual=observed_native(a.candidate,raw)
        refused[key]={"source_sha256":digest(raw),"expected":error,"matched":actual=={"schema":1,"parse_error":error},"actual":actual}
    retention=[]
    for mode, proof in ledger["proof_by_mode"].items():
        if mode=="default_inert":
            command="snapshot-dom"
            stored=proof["verified_source_sha256_by_id"]
        elif mode=="scripting_flag_enabled_inert":
            command="snapshot-parse-scripting-enabled"
            stored={key:row["source_sha256"] for key,row in proof["source_and_tree_sha256_by_id"].items()}
        else:
            assert mode=="snapshot-parse-inert"
            command=mode
            stored={row["id"]:row["source_sha256"] for row in proof}
        for key,sha in stored.items():
            raw=cases[key][0]
            assert digest(raw)==sha
            retention.append((key,command,raw))
    def retain(row):
        key,mode,raw=row
        old,new=[subprocess.run([str(binary),mode],input=raw,capture_output=True,timeout=10) for binary in (a.base,a.candidate)]
        same=(old.returncode,old.stdout,old.stderr)==(new.returncode,new.stdout,new.stderr) and old.returncode==0
        return key, mode, same, [digest(old.stdout),digest(new.stdout)]
    with ThreadPoolExecutor(4) as pool:
        retained=list(pool.map(retain,retention))
    out={"schema":1,"revision":PIN,"prior_ledger_sha256":digest(ledger_bytes),"native_sha256":digest(a.candidate.read_bytes()),
         "baseline_sha256":digest(a.base.read_bytes()),"chromium_sha256":CHROME_HASH,"chromium_version":version,
         "native_profile":"snapshot-parser-writes","chromium_csp":POLICY,
         "cases":results,"refusal_controls":refused,"prior_cli_retention":retained}
    a.output.write_text(json.dumps(out,ensure_ascii=True,indent=2)+"\n")
    summary={"originals":sum(r["matched"] and r["original"] and not r["baseline_inert_matches"] for r in results),
             "controls":sum(r["matched"] and not r["original"] for r in results),"refusals":sum(r["matched"] for r in refused.values()),
             "retained":sum(r[2] for r in retained)}
    print(json.dumps(summary))
    return int(summary!={"originals":2,"controls":len(controls),"refusals":len(negative),"retained":1950})

if __name__=="__main__":
    raise SystemExit(main())
