#!/usr/bin/env python3
"""Native parser callback differential against independently executed Chromium JS."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
CSP = "default-src 'none'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none'"
URL = "http://127.0.0.1:31992/parser.html"
TREE = """() => {
  const nodes=[];
  function walk(root,parent) {
    for(const n of root.childNodes) {
      if(n.nodeType===1) {
        const id=nodes.length;
        nodes.push({kind:"element",value:n.localName,parent,namespace:n.namespaceURI,attributes:[...n.attributes].map(a=>[a.namespaceURI??"",a.name,a.value]).sort()});
        walk(n.localName==="template"&&n.namespaceURI==="http://www.w3.org/1999/xhtml"?n.content:n,id);
      } else if(n.nodeType===3||n.nodeType===8) {
        nodes.push({kind:n.nodeType===3?"text":"comment",value:n.data,parent,namespace:null,attributes:[]});
      }
    }
  }
  walk(document,null);
  return nodes;
}"""


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def canonical(rows):
    return digest(json.dumps(rows, ensure_ascii=True, sort_keys=True).encode())


def script(js):
    return "<script>" + js + "</script>"


def setid(key,attr,value):
    return {"set_by_id":{"key":key,"attr":attr,"value":value}}


def settag(tag,index,attr,value):
    return {"set_by_tag":{"tag":tag,"index":index,"attr":attr,"value":value}}


def expectattr(key,attr,value):
    return {"expect_attr_by_id":{"key":key,"attr":attr,"value":value}}


def make_cases():
    for tag in ("b","i","strong","em","small","u","nobr"):
        js="document.getElementById('old').setAttribute('ID','new')"
        yield f"reconstruct-original-token-{tag}", (
            f"<!doctype html><p><{tag} id='old'>A{script(js)}</p>later</{tag}>",
            [[setid("old","ID","new")]])
    for tag in ("font","b","em","small","i"):
        js=f"document.getElementsByTagName('{tag.upper()}')[2].setAttribute('title','live')"
        yield f"ark-original-attributes-{tag}", (
            "!doctype html><p>"+f"<{tag} title='authored'>"*3+script(js)+f"<{tag} title='authored'><p>tail",
            [[settag(tag.upper(),2,"title","live")]])
    for suffix_name,suffix in (("foster-text","later text"),("foster-element","<b>tail</b>"),("cell","<td>cell</td>")):
        js="const chosen=document.getElementsByTagName('table')[0];document.documentElement.remove();document.appendChild(chosen)"
        yield f"re-root-{suffix_name}",(
            "<!doctype html><!--leading--><table><tr>"+script(js)+suffix+"</table><!--trailing-->",
            [[{"save_tag":{"tag":"table","index":0}},"remove_root","expect_missing_document_element","append_saved_at_root"]])
    js="document.getElementById('table').remove()"
    yield "removed-table-foster-falls-back-to-stack-parent",(
        "<!doctype html><main><table id='table'><tr>"+script(js)+"fostered-text</table></main>",
        [[{"remove_by_id":"table"}]])
    js="const elem=document.getElementById('target');elem.remove();elem.setAttribute('title','detached')"
    yield "detached-handle-and-live-order", (
        "<div id='target'><i>removed</i></div><p id='target'>second"+script(js)+"</p>",
        [[{"remove_by_id":"target"},{"set_removed":{"attr":"title","value":"detached"}}]])
    js="if(document.getElementById('future')) throw 0;document.getElementById('now').setAttribute('ID','id-changed');if(document.getElementById('id-changed').getAttribute('id')!=='id-changed') throw 1"
    yield "streaming-lookup-immediately-reflects-identity",(
        "<main id='now'>present"+script(js)+"<div id='future'>absent during script</div></main>",
        [[{"expect_missing_id":"future"},setid("now","ID","id-changed"),expectattr("id-changed","id","id-changed")]])
    js="if(document.getElementById('inert')) throw 0;document.getElementsByTagName('P')[0].setAttribute('data-added','value')"
    yield "template-fragment-excluded-from-lookups",(
        "<template><p id='inert'>hidden</p></template><p>present"+script(js),
        [[{"expect_missing_id":"inert"},settag("P",0,"data-added","value")]])
    js="document.getElementById('svg').setAttribute('viewBox','5 5 24 24')"
    yield "svg-case-sensitive-attributes",(
        "<svg id='svg' viewBox='0 0 24 24'><path/></svg>"+script(js), [[setid("svg","viewBox","5 5 24 24")]])
    js1="document.getElementById('first').setAttribute('id','second')"
    js2="document.getElementById('second').setAttribute('title','seen by next independent script')"
    yield "independent-script-observes-existing-tree-edits",(
        "<article id='first'>one"+script(js1)+"two"+script(js2)+"three</article>",
        [[setid("first","id","second")],[setid("second","title","seen by next independent script")]])
    # Immediate removal after execution must not resurrect the parser's
    # original HTML element despite references held by the open stack.
    js="document.documentElement.remove()"
    yield "removed-document-element-not-resurrected",(
        "<!doctype html><main>"+script(js)+"<p>unattached tail</p></main>", [["remove_root"]])


# Each audited original below is presented byte-for-byte to Chromium. Its
# Zig counterpart is a native capability replay, NOT execution of its JS.
# This suite cannot add WPT credit; it diagnoses the tree layer separately
# from the still-missing JS DOM host object bindings.
ORIGINALS = {
    "860d900da65d5fba204bf3446a0a318c139416a2aaf47f42ef44ae929dde139e": [[setid("A","id","B")]],
    "3f16c37d5baf050d2de9198e91fbdff4b3410ea7c704c3edadd03541b252cf7e": [[settag("font",2,"size","5")]],
    "3e3751b135e245a72e493bf0f3a4b10fb06adf1900c8357295f88b61c113074f": [[{"save_tag":{"tag":"table","index":0}},"remove_root","append_saved_at_root"]],
    "733a43224d4408344ae6add1ea6cbbe7c8c8dc33d5b72021430f848ca80e649f": [[{"save_tag":{"tag":"table","index":0}},"remove_root","append_saved_at_root"]],
}


def official(wpt, git):
    from wide_html import load_inventory, object_id, split_fixture_fields, upstream_projection
    seen=set()
    for path,blob in load_inventory(git):
        if Path(path).name not in ("scripted_adoption01.dat","scripted_ark.dat","scripted_foster01.dat"):
            continue
        body=(wpt / path).read_bytes()
        assert object_id(body)==blob
        for i, fields in enumerate(split_fixture_fields(body),1):
            raw=fields["data"].removesuffix(b"\n")
            sha=digest(raw)
            assert sha in ORIGINALS and "script-on" in fields
            seen.add(sha)
            rows=upstream_projection(fields["document"].decode("utf-8").split("\n"))
            expected=[{**{k:r[k] for k in ("kind","value","parent","namespace")},
                       "attributes": sorted([[a["namespace"] or "",a["local_name"],a["value"]] for a in r["attributes"]])} for r in rows]
            yield f"{Path(path).name}:{i:04d}", (raw.decode("utf-8"), ORIGINALS[sha]), {"git_blob":blob,"expected":expected}
    assert seen==set(ORIGINALS)


def native(binary, source, steps):
    raw=json.dumps({"source":source,"steps":[[{op:{}} if isinstance(op,str) else op for op in s] for s in steps]}).encode()
    p=subprocess.run([str(binary)],input=raw,capture_output=True,check=True,timeout=10)
    result=json.loads(p.stdout)
    if "parse_error" in result:
        return result
    return [
        {**{k:n[k] for k in ("kind","value","parent","namespace")},
         "attributes":sorted([[a["namespace"] or "",a["name"],a["value"]] for a in n["attributes"]])}
        for n in result["observation"]["rows"]
    ]


def main():
    p=argparse.ArgumentParser()
    for k in ("browser","native","out","wpt","git"):
        p.add_argument("--"+k,type=Path,required=True)
    args=p.parse_args()
    assert digest(args.browser.read_bytes())==PIN
    results=[]
    with sync_playwright() as p:
        b=p.chromium.launch(executable_path=str(args.browser),headless=True,chromium_sandbox=True)
        version=b.version
        examples=[(key,payload,None) for key,payload in make_cases()]
        for key,(source,steps),reference in examples+list(official(args.wpt,args.git)):
            payload = source.encode()
            ctx=b.new_context(service_workers="block")
            page=ctx.new_page()
            errors=[]
            page.on("pageerror",lambda e:errors.append(str(e)))
            requested=[]
            def only_fixture(r):
                requested.append(r.request.url)
                if r.request.url==URL:
                    r.fulfill(body=payload,headers={"content-type":"text/html; charset=utf-8","content-security-policy":CSP})
                else:
                    r.abort()
            ctx.route("**/*",only_fixture)
            page.goto(URL,wait_until="load",timeout=5000)
            chromium=page.evaluate(TREE)
            ctx.close()
            assert not errors and requested==[URL], (key,errors,requested)
            actual=native(args.native,source,steps)
            matched=actual==chromium and (reference is None or chromium==reference["expected"])
            results.append({
                "case":key,"source_sha256":digest(payload),"native_tree_sha256":canonical(actual),
                "chromium_tree_sha256":canonical(chromium),"matched":matched,
                "scored":False,
                **({"wpt_git_blob":reference["git_blob"],"wpt_tree_sha256":canonical(reference["expected"])} if reference else {}),
                **({"native":actual,"chromium":chromium} if not matched else {}),
            })
        b.close()
    refusals = [
        ("second-root", "<table><tr>"+script("void 0"), [[{"save_tag":{"tag":"table","index":0}},"append_saved_at_root"]], "ParserDocumentHasElement"),
        ("callback-failure", "<main id='a'>"+script("void 0"), [[setid("a","id","changed"),"fail"]], "SyntheticHostFailure"),
        ("invalid-attribute", "<main id='a'>"+script("void 0"), [[setid("a","not a name","changed")]], "UnsupportedParserAttributeName"),
        ("mutation-limit", "<main id='a'>"+script("void 0"), [[setid("a","title","value")]*65], "ParserMutationLimit"),
    ]
    negative=[]
    for key,source,steps,error in refusals:
        actual=native(args.native,source,steps)
        negative.append({"case":key,"matched":actual=={"parse_error":error},"expected":error,"actual":actual})
    output={
        "scope":"Authored component comparison using same HTML/actual Chromium JS vs equivalent native parser capability callbacks. No Zig JS execution, not scored WPT.",
        "chromium_sha256":PIN,"chromium_version":version,
        "native_harness_sha256":digest(args.native.read_bytes()),"results":results,"negative":negative,
    }
    args.out.write_text(json.dumps(output,ensure_ascii=True,indent=2)+"\n")
    print(f"Matching={sum(r['matched'] for r in results)}/{len(results)}; refusal={sum(r['matched'] for r in negative)}/{len(negative)}")
    return int(not all(r["matched"] for r in results+negative))


if __name__=="__main__":
    raise SystemExit(main())
