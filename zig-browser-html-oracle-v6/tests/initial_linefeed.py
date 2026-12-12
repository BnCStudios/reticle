"""Checking next-token LF suppression in PRE, LISTING, and TEXTAREA."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright

CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
URL = "http://127.0.0.1:31992/newline.html"
CSP = "default-src 'none'; script-src 'unsafe-inline'; base-uri 'none'; frame-src 'none'; form-action 'none'"
ATOMS = {
    "literal": "\n", "cr": "\r", "crlf": "\r\n", "double": "\n\n", "number-ref": "&#10;",
    "name-ref": "&NewLine;", "cr-ref": "&#13;", "null-lf": "\0\n", "null": "\0",
    "null-crlf": "\0\r\n", "comment": "<!--x-->\n", "missing-name": "</>\n",
    "doctype": "<!doctype html>\n", "wrong-end": "</bogus>\n", "pi": "<?xyz>\n",
    "empty": "", "space-lf": " \n", "two-comments": "<!--a--><!--b-->\n",
    "cdata-lookalike": "<![CDATA[x]]>\n", "amp-lf": "&amp;\n",
}


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def write(raw):
    return "<script>document.write(" + json.dumps(raw).replace("<", "\\x3c") + ")</script>"


def cases():
    for tag in ("pre", "listing", "textarea"):
        for name, atom in ATOMS.items():
            opening, rest = f"<{tag}>", f"Text</{tag}><p id='tail'>sibling</p>"
            raw = opening + atom + rest
            for mode in ("doc", "template", "fragment", "writer", "split"):
                if mode == "doc":
                    source = "<!doctype html><body>" + raw
                elif mode == "template":
                    source = "<!doctype html><body><template>" + raw + "</template>"
                elif mode == "fragment":
                    source = raw
                elif mode == "writer":
                    source = "<!doctype html><body>" + write(opening + atom) + rest
                else:
                    # Split a normalized input atom across two source owners.
                    # E.g. '<!doctype html' vs '>', '&#10' vs ';', '\r' vs '\n'.
                    at = max(0, len(atom.rstrip("\n")) - 1)
                    source = "<!doctype html><body>" + write(opening + atom[:at]) + atom[at:] + rest
                yield f"{tag}/{name}/{mode}", mode, source.encode(), tag


def projection(rows, tag):
    i = next(i for i, row in enumerate(rows) if row["kind"] == "element" and row["value"] == tag)
    p = next(j for j, row in enumerate(rows) if row["kind"] == "element" and row["value"] == "p")
    assert p > i and rows[i]["parent"] == rows[p]["parent"], rows
    assert "".join(r["value"] for r in rows if r["kind"] == "text" and r["parent"] == p) == "sibling"
    return [r["value"] for r in rows if r["kind"] == "text" and r["parent"] == i]


def native(exe, mode, source, tag):
    argv = (["snapshot-fragment", "html", "div"] if mode == "fragment" else
            ["snapshot-parser-writes"] if mode in ("split", "writer") else ["snapshot-parse-inert"])
    p = subprocess.run([str(exe.resolve()), *argv], input=source, capture_output=True, check=True, timeout=8)
    result = json.loads(p.stdout)
    return projection(result["nodes"] if mode == "fragment" else result["observation"]["rows"], tag)


OBSERVE = """([tag, mode, source]) => {
  let root = document;
  if (mode === "fragment") {
      root = document.createElement("div");
      root.innerHTML = source;
  } else if (mode !== "writer" && mode !== "split") {
      root = new DOMParser().parseFromString(source, "text/html");
  }
  if (mode === "template") root = root.querySelector("template").content;
  const found = root.querySelector(tag);
  const tail = root.querySelector("#tail");
  if (!found || !tail || found.parentNode !== tail.parentNode || tail.textContent !== "sibling")
      throw Error("Unexpected sibling topology");
  return [...found.childNodes].filter(n => n.nodeType === 3).map(n => n.data);
}"""


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("native", "chromium", "out"):
        p.add_argument("--" + key, type=Path, required=True)
    p.add_argument("--baseline", type=Path)
    a = p.parse_args()
    if digest(a.chromium.read_bytes()) != CHROME:
        raise ValueError("Unexpected Chromium binary")
    records = {}
    reference_differences = 0
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True)
        active = browser.new_page(service_workers="block")
        inert = browser.new_page(offline=True, service_workers="block", java_script_enabled=False)
        requests, errors = [], []
        active.on("pageerror", lambda e: errors.append(str(e)))
        def route(r):
            requests.append(r.request.url)
            if r.request.url == URL:
                r.fulfill(body=source, headers={"content-type": "text/html; charset=utf-8", "content-security-policy": CSP})
            else:
                r.abort()
        active.route("**/*", route)
        inert.route("**/*", lambda r: r.abort())
        for label, mode, source, tag in cases():
            execute = mode in ("writer", "split")
            page = active if execute else inert
            if execute:
                requests.clear()
                errors.clear()
                active.goto(URL, wait_until="load")
                assert requests == [URL] and not errors, (label, requests, errors)
            expected = page.evaluate(OBSERVE, [tag, mode, source.decode()])
            actual = native(a.native, mode, source, tag)
            if actual != expected:
                raise ValueError((label, actual, expected))
            baseline = native(a.baseline, mode, source, tag) if a.baseline else None
            if baseline is not None and baseline != expected:
                reference_differences += 1
            records[label] = [digest(source), digest(json.dumps(expected).encode()), baseline == expected if baseline is not None else None]
        browser.close()
    assert len(records) == 300
    report = {"cases": len(records), "native_matches": len(records), "baseline_executed": a.baseline is not None,
              "baseline_differences": reference_differences, "new_credits": 0, "chromium_sha256": CHROME,
              "records_sha256": digest(json.dumps(records, sort_keys=True).encode())}
    a.out.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report))


if __name__ == "__main__":
    main()
