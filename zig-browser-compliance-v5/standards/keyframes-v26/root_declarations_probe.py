"""Project the first exact Bootstrap qualified rule and verify the next blocker."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser(description=__doc__)
for opt in ("source","chromium","native","output"):
    p.add_argument("--"+opt,type=lambda s:Path(s).resolve(),required=True)
a=p.parse_args()
css=a.source.read_bytes()
assert sha256(css).hexdigest()=="9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"
assert sha256(a.chromium.read_bytes()).hexdigest()=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
m=re.search(rb":root,\[data-bs-theme=light\]\{[^{}]+\}",css)
assert m and m.start()==194
rule=m[0]
fixture=b"<!doctype html><style>"+rule+b"p{background:var(--bs-blue)}</style><p>Probe</p>"
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=["--disable-background-networking","--disable-sync"])
    page=browser.new_page(offline=True,java_script_enabled=False)
    page.set_content(fixture.decode())
    chrome=page.evaluate("""() => {
        const rule=document.styleSheets[0].cssRules[0], p=document.querySelector('p');
        return {declarations:rule.style.length,
          background:getComputedStyle(p).backgroundColor,
          inherited:getComputedStyle(p).getPropertyValue('--bs-blue').trim()};
    }""")
    browser.close()
assert chrome=={"declarations":117,"background":"rgb(13, 110, 253)","inherited":"#0d6efd"}
native=subprocess.run([str(a.native),"snapshot"],input=fixture,capture_output=True,timeout=8)
assert (native.returncode,native.stdout,native.stderr)==(1,b"",b"zig-styled-browser: DeclarationLimit\n")
a.output.write_text(json.dumps({"scope":"One exact Bootstrap qualified rule plus a tiny authored inheritance witness, not a site render.",
     "source_offset":m.start(),"rule_sha256":sha256(rule).hexdigest(),"chromium":chrome,
     "native_sha256":sha256(a.native.read_bytes()).hexdigest(),"native_error":"DeclarationLimit"},indent=2)+"\n")
