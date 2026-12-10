"""Measure only the pinned default desktop safe-area contract."""
from html import unescape
import json
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

def measure(chromium):
    source='''<!doctype html><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
<style>#w {padding:env(safe-area-inset-top, 99px) env(safe-area-inset-right, 99px)
 env(safe-area-inset-bottom, 99px) env(safe-area-inset-left, 99px);}</style>
<div id=w></div><pre id=o></pre><script>
const style=getComputedStyle(document.getElementById("w"));
document.getElementById("o").textContent=JSON.stringify({
 viewport:[innerWidth,innerHeight],
 sides:["Top","Right","Bottom","Left"].map(side=>style["padding"+side]),
});
</script>'''
    with TemporaryDirectory(prefix="isolated-css-safe-area-") as tmp:
        root=Path(tmp)
        doc=root/"probe.html"
        doc.write_text(source,encoding="utf-8")
        run=subprocess.run([str(chromium.resolve()),"--headless","--disable-background-networking",
            "--no-first-run","--window-size=1280,720","--dump-dom",
            "--user-data-dir="+str(root/"profile"),doc.as_uri()],check=True,capture_output=True,
            timeout=25,text=True)
    match=re.search(r'<pre id="o">([^<]+)</pre>',run.stdout)
    if not match:raise RuntimeError("missing safe-area viewport witness")
    witness=json.loads(unescape(match[1]))
    if witness!={"viewport":[1280,720],"sides":["0px","0px","0px","0px"]}:
        raise RuntimeError("safe-area viewport witness mismatch")
    return {"viewport":witness["viewport"],"safe_area_css_px":[int(v[:-2]) for v in witness["sides"]]}
