"""Pinned offline Chromium and native gap rendering. No network or scripts."""
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from xml.etree import ElementTree
from playwright.sync_api import sync_playwright

chromium, native, font = map(Path, sys.argv[1:4])
pinned = 'b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert sha256(chromium.read_bytes()).hexdigest() == pinned
cases = {
    'direct': ('gap:calc(2px * 3)', 6, True),
    'substituted': ('--u:2px;gap:calc(var(--u) * 3)', 6, True),
    'invalid_direct': ('gap:3px 4px;gap:calc(2px * 3) calc(2) !important', 4, True),
    'invalid_substitution': ('gap:3px 4px;--bad:2;gap:calc(2px * 3) calc(var(--bad)) !important', 0, True),
    'invalid_literal_shorthand': ('gap:8px;gap:red', 8, True),
    'invalid_literal_longhand': ('gap:8px;row-gap:-2px;column-gap:red', 8, True),
    'invalid_literal_second_axis': ('gap:8px;gap:3px red !important', 8, True),
    'existing_bad_variable_does_not_use_fallback': ('gap:8px;--bad:red;gap:var(--bad,5px)', 0, True),
    'missing_variable_uses_fallback': ('gap:8px;gap:var(--missing,5px)', 5, True),
    'later_longhand_survives_substituted_shorthand_reset': ('row-gap:9px;--bad:red;gap:var(--bad);column-gap:11px', 11, True),
    'negative_range_clamp': ('gap:calc(1px - 3px)', 0, True),
    'viewport_units': ('gap:calc(2vw + 6px)', 8, True),
    'percentage_refuses': ('gap:calc(10% + 2px)', 12, False),
    'fraction_refuses': ('gap:calc(2.5px)', 2.5, False),
}
results = {}
with sync_playwright() as pw:
    br = pw.chromium.launch(executable_path=str(chromium), chromium_sandbox=True,
        args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    ctx = br.new_context(viewport={'width':100,'height':40},offline=True,
        java_script_enabled=False, service_workers='block')
    ctx.route('**/*', lambda route: route.abort())
    page = ctx.new_page()
    for name,(declarations,expected,admit) in cases.items():
        html = ('<!doctype html><style>body{margin:0}div{display:flex;width:100px;height:20px;'
            'align-items:flex-start;'+declarations+'}'
            'span{display:block;width:20px;height:20px;background:blue}</style><div><span></span><span></span></div>')
        page.set_content(html)
        clip = page.evaluate("""() => [...document.querySelectorAll('span')].map(e=>{
          const r=e.getBoundingClientRect(); return [r.x,r.y,r.width,r.height];
        })""")
        assert clip[1][0] - (clip[0][0] + clip[0][2]) == expected, (name,clip)
        run = subprocess.run([str(native),'snapshot','--certify-static','--standards-body-flow',
            '--viewport','100','40','--font-regular',str(font)],
            input=html.encode(), capture_output=True, timeout=15)
        results[name] = {'document_sha256':sha256(html.encode()).hexdigest(),
                         'chromium':clip, 'expected_gap':expected}
        if admit:
            assert run.returncode == 0, (name,run.stderr)
            root=ElementTree.fromstring(json.loads(run.stdout)['svg'])
            boxes = [[float(r.attrib[k]) for k in ('x','y','width','height')]
                     for r in root.iter() if r.attrib.get('fill')=='#0000ff']
            assert boxes == clip, (name,boxes,clip)
            results[name]['native'] = boxes
        else:
            assert run.returncode != 0 and not run.stdout, (name,run.stdout,run.stderr)
            reason=run.stderr.decode()
            assert ('UncertifiedComputedValue' if name=='percentage_refuses'
                 else 'UnsupportedFractionalGeometry') in reason, (name,reason)
            results[name]['native_refusal'] = reason.splitlines()[-1]
    br.close()
print(json.dumps({'chromium_sha256':pinned,'native_sha256':sha256(native.read_bytes()).hexdigest(),
                  'cases':results},indent=2))
