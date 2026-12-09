"""Project Bootstrap's first actual keyframes rule; never call it a Dashboard render."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser(description=__doc__)
for name in ("chromium","native","source","output"):
    p.add_argument("--"+name,type=lambda v:Path(v).resolve(),required=True)
a=p.parse_args()
raw=a.source.read_bytes()
assert sha256(raw).hexdigest()=="9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"
m=re.search(rb"@keyframes\s+([a-zA-Z0-9_-]+)\s*\{",raw)
assert m
depth=1
offset=m.end()
while depth:
    ch=raw[offset]
    depth+=int(ch==123)-int(ch==125)
    offset+=1
rule=raw[m.start():offset]
assert not any(c in rule for c in (b"<",b"'",b'"',b"/"))
probe=b"<style>"+rule+b"</style><p>Fixture</p>"
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=["--disable-background-networking","--disable-sync"])
    page=browser.new_page(offline=True,java_script_enabled=False)
    page.set_content(probe.decode())
    observed=page.evaluate("() => Array.from(document.styleSheets[0].cssRules, r=>({name:r.name,type:r.constructor.name}))")
    browser.close()
assert observed==[{"name":m[1].decode(),"type":"CSSKeyframesRule"}]
native=subprocess.run([str(a.native),"snapshot"],input=probe,capture_output=True,timeout=8)
assert (native.returncode,native.stdout,native.stderr)==(1,b"",b"zig-styled-browser: UnsupportedAtRule\n")
a.output.write_text(json.dumps({"scope":"First exact Bootstrap keyframes rule in an owned miniature; not site rendering.",
   "bootstrap_offset":m.start(),"bootstrap_rule_sha256":sha256(rule).hexdigest(),"chromium":observed,
   "native_sha256":sha256(a.native.read_bytes()).hexdigest(),"native_error":"UnsupportedAtRule"},indent=2)+"\n")
