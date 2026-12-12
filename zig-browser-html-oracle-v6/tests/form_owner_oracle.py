"""Same-source inert form owner projection, with Chrome and exact WPT."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
BASE = "http://127.0.0.1:31995"
LOCAL = "/form-owners.html"
PREFIX = "/html/syntax/parsing-html-fragments/"
SOURCES = {
    "fragment-parse-form-owner-001.html": "fd0ae0c3345835dffb3fdbe38571da69683e6f81e9b66396ae5a496ba3675ed3",
    "fragment-parse-form-in-template-001.html": "b0cf36016c7c3b099ed78c6a0098790fe038a360ed555952efb28ebcd07cf19f",
    "fragment-parse-form-in-template-002.html": "52342aa6249414ea54792dbfba9055dee29b013155e4737ea7863f9ff8cf8943",
}
JS = {
    "/resources/testharness.js": "7a108d7cfa98ac413ddb38f82fd509fb2037dfcc25ccf466567520cbb6bdf1fa",
    "/resources/testharnessreport.js": "3777176fc736b0a78cf7617b9613b220f635daae7536ec7ebb99c61dbb525aae",
}
CONTROLS = {"button", "fieldset", "input", "object", "output", "select", "textarea"}

def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def sources(root):
    result={}
    for name,digest in SOURCES.items():
        path=PREFIX+name
        raw=(root/path.lstrip("/")).read_bytes()
        if sha(raw)!=digest:
            raise ValueError(f"Unexpected bytes: {name}")
        result[path]=raw
    for path,digest in JS.items():
        raw=(root/path.lstrip("/")).read_bytes()
        if sha(raw)!=digest:
            raise ValueError(f"Unexpected harness bytes: {path}")
        result[path]=raw
    return result

def sandbox_fixture(test, route, raw, paths):
    path=route.request.url.removeprefix(BASE)
    if path not in paths:
        route.abort()
        return
    mode = "'self' 'unsafe-inline'" if test else "'none'"
    headers={"content-type":"text/javascript; charset=utf-8" if path in JS else "text/html; charset=utf-8",
             "content-security-policy":f"default-src 'none'; script-src {mode}; form-action 'none'; base-uri 'none'"}
    route.fulfill(body=raw if path==LOCAL else paths[path],headers=headers)

def fixtures(wpt_sources):
    exact = wpt_sources[PREFIX + "fragment-parse-form-owner-001.html"]
    match = re.search(br'const MARKUP = "([^"]+)";', exact)
    assert match
    yield "pinned-wpt-misnested-owner", match[1], "div"

    for tag in sorted(CONTROLS):
        opening=f'<{tag} data-control="x"'
        close="" if tag=="input" else f"</{tag}>"
        box=lambda a="": opening+a+">"+close
        form=lambda k: f'<form id="{k}" data-form="{k}">'
        parent=form("near")
        target=form("owner")
        before="<div>"+target+"</div>"
        for name,markup in {
            "ancestor": parent+box()+"</form>",
            "nonancestor-parser-pointer": before+box()+"</form>",
            "closed-pointer": before+"</form>"+box(),
            "table-foster-pointer": "<table>"+target+"<tr><td>"+box()+"</table>",
            "forward-id": box(" form=owner")+target+"</form>",
            "backward-id": target+"</form>"+box(" form=owner"),
            "first-duplicate-not-a-form": "<span id=owner></span>"+target+box(" form=owner")+"</form>",
            "form-attached-with-explicit-elsewhere": target+"</form>"+parent+box(" form=owner")+"</form>",
            "explicit-absent-with-ancestor": parent+box(" form=absent")+"</form>",
            "explicit-empty-with-ancestor": parent+box(' form=""')+"</form>",
            "template-off-tree": "<template>"+before+box()+"</form></template>",
            "template-ancestor": "<template>"+target+box(" form=absent")+"</form></template>",
            "template-cross-root": target+"<template>"+box(" form=owner")+"</template></form>",
            "template-id-not-visible": box(" form=owner")+"<template>"+target+"</form></template>",
            "reference-decoded-id": box(' form="o&#119;ner"')+target+"</form>",
            "case-sensitive-id": box(" form=Owner")+target+"</form>",
        }.items():
            yield f"{tag}/{name}", markup.encode(), "div"
    yield "forms-not-visible-from-synthetic-template", b"<div><form></div><input type=text></form>", "template"

OBSERVE = """([mode,source,tag]) => {
  let root = document;
  if (mode === "dom-parser") root = new DOMParser().parseFromString(source, "text/html");
  if (mode === "detached-fragment") {
    root = document.createElement(tag);
    root.innerHTML=source;
    if (tag==="template") root=root.content;
  }
  const rows=[];
  function walk(node) {
    for(const e of node.children) {
      rows.push(e);
      walk(e.localName==="template"&&e.namespaceURI==="http://www.w3.org/1999/xhtml"?e.content:e);
    }
  }
  walk(root);
  return rows.flatMap((e,i)=>e.namespaceURI==="http://www.w3.org/1999/xhtml" && ["button","fieldset","input","object","output","select","textarea"].includes(e.localName)
    ? [[i,e.localName,e.form ? rows.indexOf(e.form) : null]] : []);
}"""


def native(exe, mode, raw, tag):
    args = [str(exe.resolve()), "snapshot-form-owners", mode]
    if mode == "detached-fragment":
        args += ["html",tag]
    result=json.loads(subprocess.run(args,input=raw,capture_output=True,check=True,timeout=8).stdout)
    rows=result["rows"]
    indexes, count = [], 0
    for row in rows:
        indexes.append(count if row["kind"]=="element" else None)
        count += row["kind"]=="element"
    return [[indexes[x["control"]],rows[x["control"]]["value"],None if x["form"] is None else indexes[x["form"]]]
            for x in result["owners"]]

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("native","chromium","wpt","out"):
        p.add_argument("--"+key,type=Path,required=True)
    args=p.parse_args()
    if sha(args.chromium.read_bytes())!=PIN:
        raise ValueError("Wrong Chrome build")
    locked=sources(args.wpt)
    report={}
    with sync_playwright() as pw:
        b=pw.chromium.launch(executable_path=str(args.chromium.resolve()),chromium_sandbox=True)
        tests=b.new_page(service_workers="block")
        tests.route("**/*", lambda r: sandbox_fixture(True,r,None,locked))
        wpt={}
        for name in SOURCES:
            path=PREFIX+name
            tests.goto(BASE+path)
            result=tests.locator("#log table tbody tr").all()
            assert result, name
            observed=[r.locator("td").all_inner_texts()[:2] for r in result]
            wpt[name]=[x for x in observed if x and x[0] in ("Pass","Fail")]
        assert [x[0] for x in wpt["fragment-parse-form-owner-001.html"]] == ["Pass","Fail","Pass","Pass"]
        for key in ("fragment-parse-form-in-template-001.html","fragment-parse-form-in-template-002.html"):
            assert [x[0] for x in wpt[key]] == ["Fail"]
        page=b.new_page(service_workers="block",java_script_enabled=False)
        page.route("**/*",lambda r:sandbox_fixture(False,r,raw,{LOCAL}))
        for name,raw,tag in fixtures(locked):
            for mode in ("navigable","dom-parser","detached-fragment"):
                if mode=="navigable":
                    page.goto(BASE+LOCAL)
                chrome=page.evaluate(OBSERVE,[mode,raw.decode(),tag])
                actual=native(args.native,mode,raw,tag)
                if actual!=chrome:
                    raise ValueError((name,mode,actual,chrome))
                report[name+"/"+mode]=[sha(raw),chrome]
        b.close()
    assert len(report)==342
    args.out.write_text(json.dumps({"chrome_sha256":PIN,"wpt_results":wpt,
                                    "same_input_cases":len(report),"new_credits":0,
                                    "result_sha256":sha(json.dumps(report,sort_keys=True).encode())},indent=2)+"\n")
    print(args.out.read_text())
if __name__=="__main__":
    main()
