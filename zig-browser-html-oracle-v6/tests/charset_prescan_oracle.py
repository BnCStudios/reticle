"""Observe real navigational HTML character sets without external resources."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import subprocess

from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
URL = "http://127.0.0.1:31999/html-charset.html"
LOCK = Path(__file__).with_name("charset-prescan-wpt-lock.json")
MARKER = b"<p id=probe>\xc0\xa4</p>"

def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def originals(root):
    for row in json.loads(LOCK.read_bytes()):
        file = root / row["name"]
        data = file.read_bytes()
        if sha(data) != row["sha256"]:
            raise ValueError(f"Wrong original bytes: {file.name}")
        ctype = "text/html"
        if row["headers_sha256"] is not None:
            headers = file.with_suffix(".html.headers").read_bytes()
            if sha(headers) != row["headers_sha256"]:
                raise ValueError(f"Wrong sidecar headers: {file.name}")
            for line in headers.decode().splitlines():
                if line.lower().startswith("content-type:"):
                    ctype = line.split(":", 1)[1].strip()
        yield file.name, data, ctype, "original"


def probes():
    prefixes = {
        "data": ("", ""), "comment": ("<!--", "-->"), "title": ("<title>", "</title>"),
        "textarea": ("<TEXTAREA>", "</textarea>"), "style": ("<style>", "</style>"),
        "script-data": ("<script type=application/json>", "</script>"),
        "template": ("<template>", "</template>"), "body": ("<body>", ""),
        "plaintext": ("<plaintext>", ""), "xmp": ("<xmp>", "</xmp>"),
        "noscript": ("<head><noscript>", "</noscript>"),
        "quoted-div-attribute": ("<div title='", "'></div>"),
        "doctype": ('<!DOCTYPE html PUBLIC "', '">'), "iframe": ("<iframe>", "</iframe>"),
        "noembed": ("<noembed>", "</noembed>"), "noframes": ("<noframes>", "</noframes>"),
        "svg-title": ("<svg><title>", "</title></svg>"),
        "svg-style": ("<svg><style>", "</style></svg>"),
        "svg-script": ("<svg><script>", "</script></svg>"),
        "near-end-tag": ("<textarea></textareafoo>", "</textarea>"),
    }
    tokens = {
        "charset": "<meta charset=iso-8859-2>",
        "upper": "<META CHARSET=ISO-8859-2>",
        "pragma": '<meta content="text/html; charset=iso-8859-2" http-equiv=Content-Type>',
        "invalid": "<meta charset=not-an-encoding>",
    }
    for name, (start, end) in prefixes.items():
        for at, text in tokens.items():
            for label, choice in ("fallback", ""), ("follow-meta", "<meta charset=iso-8859-15>"):
                source = ("<!doctype html>" + start + text + end + choice).encode() + MARKER
                yield f"{name}/{at}/{label}", source, "text/html", "probe"
    for name, text in {
        "duplicate": "<meta charset=not-an-encoding CHARSET=iso-8859-2>",
        "entity-label": '<meta charset="iso-8859-&#50;">',
    }.items():
        source = ("<!doctype html>" + text + "<meta charset=windows-1252>").encode() + MARKER
        yield name, source, "text/html", "retained-difference"
    for n in (1010, 1023, 1024, 1025):
        source = b"<!doctype html>" + b" " * n + b"<meta charset=iso-8859-2>" + MARKER
        yield f"cap/{n}", source, "text/html", "retained-cap"


def native(exe, raw, header):
    label = header.partition("charset=")[2].strip() if "charset=" in header else "-"
    args = [str(exe.resolve()),"snapshot-html-bytes",label,"windows-1252","disabled"]
    d = json.loads(subprocess.run(args,input=raw,capture_output=True,check=True,timeout=8).stdout)
    nodes = d["observation"]["rows"]
    pos = next((i for i, r in enumerate(nodes) if r["value"] == "p" and any(
        a["name"] == "id" and a["value"] == "probe" for a in r["attributes"])), None)
    text = None if pos is None else "".join(r["value"] for r in nodes if r["parent"] == pos and r["kind"] == "text")
    return [d["encoding"].lower(), text], d["provenance"]


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("native","chromium","wpt","out"):
        p.add_argument("--"+name,type=Path,required=True)
    p.add_argument("--baseline",type=Path)
    a=p.parse_args()
    if sha(a.chromium.read_bytes()) != PIN:
        raise ValueError("Wrong Chrome executable")
    counts, report = Counter(), {}
    with sync_playwright() as pw:
        b = pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True)
        page = b.new_page(service_workers="block",java_script_enabled=False)
        def serve(route):
            if route.request.url != URL:
                route.abort()
                return
            route.fulfill(body=raw,headers={"content-type":header,"content-security-policy":"default-src 'none'"})
        page.route("**/*",serve)
        for name,raw,header,scope in [*originals(a.wpt),*probes()]:
            page.goto(URL)
            chrome = page.evaluate("()=>[document.characterSet.toLowerCase(),document.getElementById('probe')?.textContent??null]")
            result, origin = native(a.native,raw,header)
            prior = native(a.baseline,raw,header) if a.baseline else None
            if scope in ("probe","original"):
                if result != chrome:
                    raise ValueError((name,result,chrome))
                counts[scope] += 1
                if result[1] is not None:
                    counts["visible_decoded_text"] += 1
                if prior and prior[0] != chrome:
                    counts["prior_differences"] += 1
            else:
                counts[scope] += 1
                if prior and (result,origin) != prior:
                    raise ValueError((name, "changed out-of-scope case", result, prior))
                if scope == "retained-cap" and origin != "fallback":
                    raise ValueError((name, "prescan crossed cap"))
                if result != chrome:
                    counts[scope+"-chrome-difference"] += 1
            report[name] = [sha(raw),chrome,result,origin,prior]
        b.close()
    assert counts["original"]==13 and counts["probe"]==160
    data={"chromium_sha256":PIN, **counts,"receipt_sha256":sha(json.dumps(report,sort_keys=True).encode()),
          "new_credits":0}
    print(data)
    a.out.write_text(json.dumps(data,indent=2)+"\n")

if __name__=="__main__":
    main()
