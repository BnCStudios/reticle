"""Compare exact document head insertion phases and whitespace tokens."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
URL = "http://127.0.0.1:31992/head-character-tokens.html"
CSP = "default-src 'none'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none'"
PREFIXES = {
    "initial": "", "before-html": "<!doctype html>", "before-head": "<!doctype html><html>",
    "in-head": "<!doctype html><html><head>", "after-title": "<!doctype html><head><title>First</title>",
    "after-head": "<!doctype html><head></head>", "in-noscript": "<!doctype html><head><noscript>",
    "body-control": "<!doctype html><body>", "writer-in-head": "<!doctype html><head>",
    "writer-after-head": "<!doctype html><head></head>", "html-fragment": "",
}
ATOMS = {
    "literal-space": " ", "literal-crlf": "\r\n", "number-space": "&#32;", "padded-space": "&#00032;",
    "hex-space": "&#x20;", "hex-tab": "&#x9;", "hex-lf": "&#x0A;", "hex-cr": "&#x0D;",
    "named-tab": "&Tab;", "named-lf": "&NewLine;", "mixed-text": " &#32;x",
    "mixed-space": "&#32;&Tab;&#xA; ", "zero-reference": "&#32;&#x00;",
    "nbsp": "\u00a0", "nonspace": "x", "amp": "&amp;", "comment-tab": "<!---->&Tab;",
    "no-semicolon": "&#32", "nested-ref": "&#38;Tab;", "named-no-semicolon": "&NewLine",
    "named-nonspace": "&nGtv;", "unicode-zero": "&#x200B;",
}
SUFFIX = '<meta name="theme" content="value"><style>div{}</style><title>Title</title><p id="actual">tail'


def sha(data):
    return hashlib.sha256(data).hexdigest()


def authored():
    for mode, prefix in PREFIXES.items():
        for name, atom in ATOMS.items():
            if mode.startswith("writer"):
                # Use the actual parser insertion point, split a reference across
                # the write's bytes and the authenticated original source.
                at = len(atom) // 2
                atom = "<script>document.write(" + json.dumps(atom[:at]).replace("<", "\\x3c") + ")</script>" + atom[at:]
            yield mode + "/" + name, mode, (prefix + atom + SUFFIX).encode(), False
        if mode not in ("body-control", "html-fragment") and not mode.startswith("writer"):
            for s, atom in enumerate(("\0", "\0&#32;", "\0 \t")):
                yield mode + "/raw-nul-" + str(s), mode, (prefix + atom + SUFFIX).encode(), True


OBSERVE = """([mode,source]) => {
    let root = document;
    if (mode === "html-fragment") {
        root = document.createElement("html");
        root.innerHTML = source;
    } else if (!mode.startsWith("writer")) {
        root = new DOMParser().parseFromString(source, "text/html");
    }
    const rows = [];
    function walk(node,parent) {
      for (const n of node.childNodes) {
        if (n.nodeType === 1) {
          let i = rows.length;
          rows.push(["element", n.localName, parent, n.namespaceURI, Array.from(n.attributes, a => [a.name,a.value]).sort()]);
          walk(n,i);
        } else if (n.nodeType === 3) rows.push(["text",n.data,parent,null,[]]);
      }
    }
    walk(root,null);
    return rows;
}"""


def native(exe, mode, source):
    command = (["snapshot-parser-writes"] if mode.startswith("writer") else
               ["snapshot-fragment", "html", "html"] if mode == "html-fragment" else ["snapshot-parse-inert"])
    result = subprocess.run([str(exe.resolve()), *command], input=source, check=True, capture_output=True, timeout=8)
    output = json.loads(result.stdout)
    rows = output["nodes"] if mode == "html-fragment" else output["observation"]["rows"]
    mapping, kept = {}, []
    for i, row in enumerate(rows):
        if row["kind"] not in ("element", "text"):
            continue
        parent = None if row["parent"] is None else mapping[row["parent"]]
        mapping[i] = len(kept)
        kept.append([row["kind"], row["value"], parent, row["namespace"],
                     sorted([[a["name"],a["value"]] for a in row["attributes"]])])
    return kept


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("native","chrome","out"):
        p.add_argument("--" + key, required=True, type=Path)
    p.add_argument("--baseline", type=Path)
    args = p.parse_args()
    if sha(args.chrome.read_bytes()) != PIN:
        raise ValueError("Unexpected Chromium binary")
    counts, receipts = Counter(), {}
    with sync_playwright() as pw:
        b = pw.chromium.launch(executable_path=str(args.chrome.resolve()), chromium_sandbox=True)
        active = b.new_page(service_workers="block")
        inert = b.new_page(offline=True, service_workers="block", java_script_enabled=False)
        requests, errors = [], []
        active.on("pageerror", lambda e: errors.append(str(e)))
        def route(r):
            requests.append(r.request.url)
            if r.request.url == URL:
                r.fulfill(body=source, headers={"content-type":"text/html; charset=utf-8", "content-security-policy":CSP})
            else:
                r.abort()
        active.route("**/*", route)
        inert.route("**/*", lambda r: r.abort())
        for name, mode, source, raw_nul in authored():
            page = inert
            if mode.startswith("writer"):
                page = active
                requests.clear()
                errors.clear()
                page.goto(URL, wait_until="load")
                assert requests == [URL] and not errors, (name,requests,errors)
            reference = page.evaluate(OBSERVE, [mode,source.decode()])
            actual = native(args.native, mode, source)
            baseline = native(args.baseline, mode, source) if args.baseline else None
            if raw_nul:
                counts["raw_nul_not_claimed"] += 1
                if baseline is not None and actual != baseline:
                    raise ValueError((name, "raw NUL behavior changed"))
                if actual != reference:
                    counts["raw_nul_chrome_differences"] += 1
            else:
                if actual != reference:
                    raise ValueError((name, actual, reference))
                counts["matches"] += 1
                if baseline is not None and baseline != reference:
                    counts["fixed"] += 1
            receipts[name] = [sha(source), sha(json.dumps(actual).encode()), sha(json.dumps(reference).encode()),
                              baseline == reference if baseline is not None else None, raw_nul]
        b.close()
    assert counts["matches"] == 242 and counts["raw_nul_not_claimed"] == 21
    record = {**counts, "chrome_sha256": PIN, "baseline_executed": bool(args.baseline),
              "receipt_sha256": sha(json.dumps(receipts, sort_keys=True).encode()), "new_credits": 0}
    args.out.write_text(json.dumps(record, indent=2) + "\n")
    print(record)


if __name__ == "__main__":
    main()
