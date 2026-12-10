"""Offline pinned Chromium oracle for the selector-shadow migration."""
import hashlib
import json
import sys
from pathlib import Path
from playwright.sync_api import sync_playwright

chromium = Path(sys.argv[1]).resolve()
pin = hashlib.sha256(chromium.read_bytes()).hexdigest()
assert pin == "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
# Full selector, parse support, count, and which declaration wins.
# The later twin class rule has specificity (0, 2, 0).
cases = [
    (":is(#missing,.live)", True, 1, "red"),
    (":where(#missing,.live)", True, 1, "blue"),
    (":is(:--unimplemented-xyz,.live)", True, 1, "blue"),
    (":where(:--unimplemented-xyz,.live)", True, 1, "blue"),
    (":is(:--unimplemented-xyz)", True, 0, "blue"),
    (".live,:--unimplemented-xyz", False, None, "blue"),
    (".live,#missing", True, 1, "blue"),
    ("#subject,.live", True, 1, "red"),
    (":where(:--unimplemented-xyz,:--bogus-xyz)", True, 0, "blue"),
    (":not(:--unimplemented-xyz,.missing)", False, None, "blue"),
    (".live:not(.missing)", True, 1, "blue"),
    (":is(#missing,.lost)", True, 0, "blue"),
    (".missing:has(+ .live)", True, 0, "blue"),
    (".live:has(> .kid)", True, 1, "blue"),
    (".live:has(+ .sib)", True, 1, "blue"),
    (".live:has(> .sib)", True, 0, "blue"),
    (r":is(#missing,.l\69 ve)", True, 1, "red"),
    (":is(#missing,.live):where(.ready)", True, 1, "red"),
    (":is(#missing,:is(.live,.lost))", True, 1, "red"),
]
colors = {"red":"rgb(255, 0, 0)", "blue":"rgb(0, 0, 255)"}
rows = []
with sync_playwright() as pw:
    br = pw.chromium.launch(executable_path=str(chromium), chromium_sandbox=True,
        args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    ctx=br.new_context(offline=True, java_script_enabled=False, service_workers="block")
    ctx.route("**/*",lambda r:r.abort())
    page=ctx.new_page()
    for selector, valid, count, color in cases:
        page.set_content("<style>" + selector + "{color:red}.live.ready{color:blue}</style>"
            "<div class='live ready' id='subject'><span class='kid'></span></div><div class='sib'></div>")
        actual=page.evaluate("""s => {
          const support=CSS.supports('selector(' + s + ')');
          let count=null;
          try { count=document.querySelectorAll(s).length; } catch {}
          return [document.styleSheets[0].cssRules.length === 2,count,getComputedStyle(document.querySelector('#subject')).color,support];
        }""",selector)
        assert actual[:3] == [valid,count,colors[color]], (selector,actual,valid,count,color)
        rows.append({"selector":selector,"valid":actual[0],"matches":actual[1],"subject_color":actual[2],"supports_selector":actual[3]})
    br.close()
print(json.dumps({"chromium_sha256":pin,"rows":rows},indent=2))
