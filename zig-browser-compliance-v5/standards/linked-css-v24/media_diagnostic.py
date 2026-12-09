"""Find the earliest media clause in the exact Bootstrap sheet and test it in isolation."""
from hashlib import sha256
from pathlib import Path
import argparse
import json
import re
import subprocess
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser(description=__doc__)
for name in ("sheet","native","chromium","output"):
    p.add_argument("--"+name,type=lambda s:Path(s).resolve(),required=True)
a=p.parse_args()
sheet=a.sheet.read_bytes()
assert sha256(sheet).hexdigest()=="9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"
assert sha256(a.chromium.read_bytes()).hexdigest()=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
media=re.search(rb"@media\s*([^{}]+)\{",sheet)
assert media and media[1]==b"(prefers-reduced-motion:no-preference)"
rows=[]
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=["--disable-background-networking","--disable-sync"])
    ctx=browser.new_context(offline=True,java_script_enabled=False)
    page=ctx.new_page()
    for clause in (media[1],b"(min-width:1px)"):
        fixture=b"<style>@media "+clause+b"{#target{color:#112233}}</style><p id=target>Sample</p>"
        page.set_content(fixture.decode())
        observed=page.evaluate("""() => getComputedStyle(document.querySelector("#target")).color""")
        run=subprocess.run([str(a.native),"snapshot"],input=fixture,capture_output=True,timeout=5)
        rejected=run.stderr.decode().strip()
        chrome_applied=observed=="rgb(17, 34, 51)"
        assert chrome_applied
        if clause==media[1]:
            assert (run.returncode,run.stdout,rejected)==(1,b"","zig-styled-browser: UnsupportedMedia")
        else:
            assert run.returncode==0 and "#112233" in json.loads(run.stdout)["svg"]
        rows.append({"clause":clause.decode(),"chromium_applied":chrome_applied,"native_exit":run.returncode,"native_error":rejected})
    browser.close()
a.output.write_text(json.dumps({"scope":"The first exact media clause projected into an owned fixture, plus one viewport-query control. Not a site render.",
     "source_offset":media.start(),"cases":rows},indent=2)+"\n")
