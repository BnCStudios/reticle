"""Reference snapshots around the HTML after-body insertion modes."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess

from playwright.sync_api import sync_playwright

from comment_wpt import expected_rows
from template_contents_wpt import split_fixture_fields

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
BASE = "http://127.0.0.1:31996/body-end.html"
LOCKS = {
    "tests1.dat": "aada6e3d12d624051bc978694475bd6a12bcedd7758781ba62425314684d23f3",
    "tests15.dat": "ef784ece74cbd760da3a6947aaf4478810246b73c753f25a04be4d11dd806b2d",
    "tests19.dat": "cb2f0875d14da9d96f939b7d549953f8f26e70ea14861935d07d828ab04e0e1d",
    "webkit01.dat": "063ca232535a792fa238ae769eeb0ddcc9bd2ee961d3da327ca134612d35d93c",
}


def sha(data):
    return hashlib.sha256(data).hexdigest()


def project(rows):
    return [[r["kind"], r["parent"], r["value"], r["namespace"],
             sorted([(a["namespace"] or "", a["local_name"], a["value"]) for a in r["attributes"]])]
            for r in rows]


def cases(wpt):
    base = wpt / "html/syntax/parsing/resources"
    for filename, digest in LOCKS.items():
        raw = (base / filename).read_bytes()
        if sha(raw) != digest:
            raise ValueError(f"Unexpected pinned bytes: {filename}")
        for i, fields in enumerate(split_fixture_fields(raw), 1):
            src = fields["data"].removesuffix(b"\n")
            if "document-fragment" in fields or "script-on" in fields:
                continue
            if not re.search(br"</(?:body|html)>[\s\S]*<!--", src, re.I):
                continue
            if re.search(br"<(?:script|iframe|frame|img|object|embed|base|link|audio|video)\b|://", src, re.I):
                continue
            expected = project(expected_rows(fields["document"].decode().split("\n")))
            yield f"{filename}:{i:04d}", src, False, expected
    atoms = [
        "", " \t\r\n", "&#32;", "&Tab;", "&NewLine;", "&#13;", "&Tab;&#x20;\n",
        "&amp;Tab;", "&#160;", " &#32;z", "z", "<html class=probe>", "&#32;<html id=merged>&Tab;",
        "<!doctype html>", "</x>", "<b>x</b>", "<body id=merged>", "<?leaf meta>",
        "<html id=one><html id=two>", "<head>", "&Tab;<?leaf meta>",
    ]
    for end in ("</body>", "</body></html>", "</html>"):
        for body in ("<body>text", "<body><b>text", "<body><pre>text</pre>"):
            for i, atom in enumerate(atoms):
                text = f"<!doctype html>{body}{end}{atom}<!--watch--></html><!--tail-->"
                yield f"document/{end}/{body}/{i}", text.encode(), False, None
        for i, atom in enumerate(atoms):
            part = json.dumps(end + atom[:len(atom)//2]).replace("<", "\\x3c")
            raw = f"<!doctype html><body><b>start</b><script>document.write({part})</script>"
            raw += atom[len(atom)//2:] + "<!--written--></html><!--end-->"
            yield f"writer/{end}/{i}", raw.encode(), True, None


OBSERVE = """([source,writer]) => {
  const doc = writer ? document : new DOMParser().parseFromString(source,"text/html");
  const rows = [];
  function walk(current, parent) {
    for (const n of current.childNodes) {
      if (n.nodeType === 1) {
        let i = rows.length;
        rows.push(["element",parent,n.localName,n.namespaceURI,[...n.attributes].map(a=>[a.namespaceURI||"",a.localName,a.value]).sort()]);
        walk(n.localName === "template" && n.namespaceURI === "http://www.w3.org/1999/xhtml" ? n.content : n,i);
      } else if (n.nodeType === 3 || n.nodeType === 8 || n.nodeType === 7) {
        rows.push([n.nodeType === 3?"text":n.nodeType === 8?"comment":"processing_instruction",parent,n.data,null,[]]);
      }
    }
  }
  walk(doc,null);return rows;
}"""


def canonical(rows):
    return json.loads(json.dumps(rows))


def native(exe, source, writer):
    p = subprocess.run([str(exe.resolve()), "snapshot-parser-writes" if writer else "snapshot-parse-inert"],
                       input=source, capture_output=True, check=True, timeout=8)
    return canonical(project(json.loads(p.stdout)["observation"]["rows"]))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("native", "chromium", "wpt", "out"):
        p.add_argument("--" + key, required=True, type=Path)
    p.add_argument("--baseline", type=Path)
    a = p.parse_args()
    if sha(a.chromium.read_bytes()) != PIN:
        raise ValueError("Unexpected Chrome executable")
    counts, report = Counter(), {}
    with sync_playwright() as pw:
        b = pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True)
        script = b.new_page(service_workers="block")
        inert = b.new_page(offline=True, service_workers="block", java_script_enabled=False)
        requests, errors = [], []
        script.on("pageerror", lambda e: errors.append(str(e)))
        def route(r):
            requests.append(r.request.url)
            if r.request.url == BASE:
                r.fulfill(body=source, headers={"content-type": "text/html; charset=utf-8",
                    "content-security-policy": "default-src 'none'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"})
            else:
                r.abort()
        script.route("**/*", route)
        inert.route("**/*", lambda r: r.abort())
        for key, source, writer, expected in cases(a.wpt):
            page = script if writer else inert
            if writer:
                requests.clear()
                errors.clear()
                page.goto(BASE)
                assert requests == [BASE] and not errors, (key, requests, errors)
            chrome = page.evaluate(OBSERVE, [source.decode(),writer])
            got = native(a.native, source, writer)
            old = native(a.baseline, source, writer) if a.baseline else None
            if got != chrome:
                raise ValueError((key, got, chrome))
            counts["pinned" if expected is not None else "authored"] += 1
            if old is not None and old != chrome:
                counts["baseline_differences"] += 1
            if expected is not None and chrome != canonical(expected):
                counts["pinned_reference_differences"] += 1
            report[key] = [sha(source), sha(json.dumps(chrome).encode()), old == chrome if old is not None else None]
        b.close()
    assert counts["pinned"] == 12 and counts["authored"] == 252 and counts["pinned_reference_differences"] == 0
    data = {"chrome_sha256": PIN, "matches": len(report), **counts,
            "receipt_sha256": sha(json.dumps(report, sort_keys=True).encode()), "new_credits": 0}
    print(data)
    a.out.write_text(json.dumps(data,indent=2)+"\n")


if __name__ == "__main__":
    main()
