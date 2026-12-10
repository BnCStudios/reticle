"""Script preparation behavior on authored, network-blocked Chromium only."""
import argparse, hashlib, html, json
from pathlib import Path
from playwright.sync_api import sync_playwright

ap=argparse.ArgumentParser()
ap.add_argument("--chromium", type=Path, required=True)
ap.add_argument("--out", type=Path, required=True)
a=ap.parse_args()
pin=hashlib.sha256(a.chromium.read_bytes()).hexdigest()
assert pin=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
types = ["", " \t\n", "\tTeXT/JAVASCRIPT\n", "application/ecmascript", "application/javascript",
         "application/x-ecmascript", "application/x-javascript", "text/ecmascript", "text/javascript",
         *[f"text/javascript1.{i}" for i in range(6)], "text/jscript", "text/livescript",
         "text/x-ecmascript", "text/x-javascript", "application/json", "application/ld+json", "text/plain",
         "text/javascript; charset=utf-8"]
rows=[]
with sync_playwright() as p:
    b=p.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
                         args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    ctx=b.new_context(offline=True,service_workers="block")
    ctx.route("**/*", lambda r: r.abort())
    page=ctx.new_page()
    for mime in types:
        src = "<!doctype html><p id=before></p><script type='" + html.escape(mime,quote=True) + "'>" + (
            "document.getElementById('before').id = document.getElementById('later') ? 'incorrect' : 'changed';"
        ) + "</script><p id=later></p>"
        page.set_content(src)
        first, script_type, raw, following = page.evaluate("""() => [document.querySelector('p').id,
            document.querySelector('script').getAttribute('type'), document.querySelector('script').textContent,
            document.querySelector('#later').id]""")
        assert script_type == mime and raw.startswith("document.getElementById") and following == "later"
        expected = mime not in ["application/json", "application/ld+json", "text/plain", "text/javascript; charset=utf-8", " \t\n"]
        assert first == ("changed" if expected else "before"), (repr(mime),first)
        rows.append({"type":mime,"classic_executed":expected,"source_sha256":hashlib.sha256(src.encode()).hexdigest()})
    b.close()
a.out.write_text(json.dumps({"scope":"Authored pinned Chromium scripts; no external requests", "chromium_sha256":pin,"rows":rows},indent=2)+"\n")
