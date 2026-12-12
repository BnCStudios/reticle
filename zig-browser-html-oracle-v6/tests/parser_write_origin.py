"""Trace native parser writes and raw-byte ownership, with an actual Chrome tree."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
URL = "http://127.0.0.1:31992/parser-provenance.html"
CSP = "default-src 'none'; script-src 'unsafe-inline'; base-uri 'none'; frame-src 'none'; form-action 'none'"

def sha(value):
    return hashlib.sha256(value).hexdigest()

def stringify(text):
    return json.dumps(text).replace("<", "\\x3c")

def script(text):
    return "<script>document.write(" + stringify(text) + ")</script>"

def cases():
    tag = '<div id="tail">'
    tail = tag + "tail</div>"
    for inline in ("b", "i", "em", "small", "u", "s", "strong", "font"):
        start = f'<{inline} id="written">'
        end = f'</{inline}>'
        outer = start + "outer" + end
        inner = '<mark id="nested">inner</mark>'
        middle = f'<{inline} id="next">'
        nested = script(inner) + middle + "next" + end
        yield f"{inline}-write", script(outer)+tail, [outer], {"written": (1, start), "tail": (0, tag)}
        yield f"{inline}-nested", script(nested)+tail, [nested, inner], {
            "nested": (2, '<mark id="nested">'), "next": (1, middle), "tail": (0, tag)}
        part = f'<{inline} id="'
        yield f"{inline}-mixed", script(part)+'mixed">text'+end+tail, [part], {
            "mixed": (None, None), "tail": (0, tag)}
        open_only = f'<{inline} '
        yield f"{inline}-mixed-attr", script(open_only)+'id="mixed">text'+end+tail, [open_only], {
            "mixed": (None, None), "tail": (0, tag)}
        yield f"{inline}-formatting", '<p>'+script(start+"inside")+'</p>after'+end+tail, [start+"inside"], {
            "written": (1, start), "tail": (0, tag)}
        yield f"{inline}-foster", '<table>'+script(outer)+"<tr><td>cell</td></tr></table>"+tail, [outer], {
            "written": (1, start), "tail": (0, tag)}
    for tag_name in ("script", "style", "title", "noframes"):
        for depth in (1, 2, 3):
            for source_text in ("", "x&lt;y∑"):
                content = "<template>" * depth + f"<{tag_name}>{source_text}</{tag_name}>"
                content += '<mark id="sibling">kept</mark>' + "</template>" * depth
                yield (f"template-{tag_name}-{depth}-{bool(source_text)}", script(content) + tail, [content],
                       {"sibling": (1, '<mark id="sibling">'), "tail": (0, tag)})
    inert = '<template><script src="/never"></script><mark id="inert">hidden</mark></template>'
    yield "unexecuted-template",script(inert)+tail,[inert],{"inert": (1, '<mark id="inert">'),"tail": (0, tag)}

OBSERVE = """() => {
  const rows = [];
  function walk(root, parent) {
    for (const node of root.childNodes) {
      if (node.nodeType === 1) {
        const i = rows.length;
        rows.push({kind: "element", parent, value: node.localName, namespace: node.namespaceURI,
          attributes: [...node.attributes].map(a => [a.namespaceURI || "",a.name,a.value]).sort()});
        walk(node.localName === "template" && node.namespaceURI === "http://www.w3.org/1999/xhtml" ? node.content : node, i);
      } else if (node.nodeType === 3) {
        rows.push({kind: "text", parent, value: node.data, namespace: null, attributes: []});
      }
    }
  }
  walk(document, null);
  return rows;
}"""

def native(exe, command, source):
    p = subprocess.run([str(exe),command], input=source, capture_output=True, check=True, timeout=8)
    return json.loads(p.stdout)

def rows(items):
    return [{**{k:row[k] for k in ("kind","parent","value","namespace")},
             "attributes": sorted([[a["namespace"] or "",a["name"],a["value"]] for a in row["attributes"]])}
            for row in items]

def slice_of(inputs, record):
    if "mixed" in record:
        return None
    if "original" in record:
        owner, span = 0, record["original"]
    else:
        owner, span = record["inserted"]["write"], record["inserted"]["span"]
    return owner, inputs[owner][span["start"]:span["end"]].decode()

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("native", "chromium", "out"):
        p.add_argument("--"+key, type=Path, required=True)
    p.add_argument("--baseline", type=Path)
    a = p.parse_args()
    assert sha(a.chromium.read_bytes()) == PIN
    report = {}
    ordinary = {}
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True)
        ctx = browser.new_context(service_workers="block")
        page = ctx.new_page()
        source = b""
        requests = []
        errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))
        def route(r):
            requests.append(r.request.url)
            if r.request.url == URL:
                r.fulfill(body=source, headers={"content-type":"text/html; charset=utf-8","content-security-policy": CSP})
            else:
                r.abort()
        page.route("**/*", route)
        for label, body, writes, expected in cases():
            source = ("<!doctype html><body>"+body).encode()
            requests.clear()
            errors.clear()
            page.goto(URL, wait_until="load")
            assert not errors and requests == [URL], (label,errors,requests)
            chrome = page.evaluate(OBSERVE)
            projected = native(a.native, "snapshot-parser-write-origins", source)["located"]
            model = rows([r["row"] for r in projected])
            assert model == chrome, (label,model,chrome)
            assert rows(native(a.native, "snapshot-parser-writes", source)["observation"]["rows"]) == chrome, label
            baseline_matches = a.baseline is not None and rows(native(a.baseline, "snapshot-parser-writes", source)["observation"]["rows"]) == chrome
            if label.startswith("template-"):
                content = writes[0]
                source = ("<!doctype html><body>"+content).encode()
                requests.clear()
                page.goto(URL, wait_until="load")
                assert requests == [URL], (label,requests)
                inert_chrome = page.evaluate(OBSERVE)
                assert rows(native(a.native, "snapshot-parse-inert", source)["observation"]["rows"]) == inert_chrome, label
                ordinary[label] = {"source_sha256": sha(source), "chrome_match": True,
                    "baseline_matches": a.baseline is not None and rows(native(a.baseline, "snapshot-parse-inert", source)["observation"]["rows"]) == inert_chrome}
                source = ("<!doctype html><body>"+body).encode()
            inputs = [source, *[w.encode() for w in writes]]
            found = {}
            for row in projected:
                attrs = row["row"]["attributes"]
                for i, attr in enumerate(attrs):
                    if attr["name"] != "id":
                        continue
                    key = attr["value"]
                    found.setdefault(key,[]).append({"tag":slice_of(inputs,row["start_tag"]) if row["start_tag"] else None,
                                                  "name":slice_of(inputs,row["attributes"][i]["name"]),
                                                  "value":slice_of(inputs,row["attributes"][i]["value"])})
            assert set(found) == set(expected), (label,found)
            for id, (owner, start) in expected.items():
                non_clone = found[id][0]
                for clone in found[id][1:]:
                    assert clone == {**non_clone, "tag": None}, (label, id, found)
                if owner is None:
                    assert non_clone["tag"] is None and non_clone["name"][1] == "id", (label,id,found)
                    assert non_clone["value"] == (0,id), (label,id,found)
                else:
                    assert non_clone == {"tag":(owner,start),"name":(owner,"id"),"value":(owner,id)}, (label,id,found)
            report[label] = {"source_sha256": sha(source), "normalized_tree_sha256": sha(json.dumps(chrome, sort_keys=True).encode()),
                             "request_count": len(requests), "locations_verified": len(found), "baseline_matches": baseline_matches}
        browser.close()
    for raw, err in [(b"<script>document.write(unknown)</script>", "MissingBinding"),
                     (b"<script src='/never'></script>", "UnsupportedParserScriptAttributes")]:
        got=native(a.native,"snapshot-parser-write-origins",raw)
        assert "located" not in got and got.get("parse_error") == err, got
    a.out.write_text(json.dumps({"passed": len(report), "refusals": 2, "new_credits": 0,
                                 "chrome_sha256": PIN, "baseline_comparison": a.baseline is not None, "rows": report, "standard_inert": ordinary}, indent=2)+"\n")
    print(f"{len(report)} Chrome tree and native provenance comparisons ({sum(r['baseline_matches'] for r in report.values())} baseline matches)")
    print(f"{len(ordinary)} ordinary inert Chromium matches ({sum(r['baseline_matches'] for r in ordinary.values())} baseline matches); 2 atomic refusals")

if __name__ == "__main__":
    main()
