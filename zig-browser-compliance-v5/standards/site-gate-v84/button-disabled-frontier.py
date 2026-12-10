#!/usr/bin/env python3
"""Exact archived disabled-selector state plus a scripts-off HTML positive control."""
import argparse, importlib.util,json
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
for name in ('archive','dashboard-tool','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
pins={k:(a.archive/v[0]).read_bytes() for k,v in pair.ASSETS.items()}
assert all(pair.sha(pins[k])==v[2] for k,v in pair.ASSETS.items())
raw=pins['/docs/5.3/dist/css/bootstrap.min.css']
selector='.btn.disabled,.btn:disabled,fieldset:disabled .btn'
rawhead=selector.encode()+b'{'
assert raw.count(rawhead)==1
start=raw.index(rawhead); rule=raw[start:raw.index(b'}',start)+1]
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
js="""selector=>{
  const arms=selector.split(",");
  const counts=Object.fromEntries(arms.map(q=>[q,document.querySelectorAll(q).length]));
  const controls=[...document.querySelectorAll(".btn")].map(el=>{
    const r=el.getBoundingClientRect();
    return {tag:el.localName,id:el.id,nativeDisabled:el.matches(":disabled"),
      selfDisabled:el.hasAttribute("disabled"),arms:arms.filter(q=>el.matches(q)),
      pointer:getComputedStyle(el).pointerEvents,opacity:getComputedStyle(el).opacity,
      rectCount:el.getClientRects().length};
  });
  return {viewport:[innerWidth,innerHeight],counts,controls};
}"""
res={}
for w,png in [(1280,pair.BASELINE_REFERENCE_SHA),(390,"28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3")]:
    pair.VIEW=(w,800)
    _,obs=pair.chromium(chrome,pins,lambda page:page.evaluate(js,selector))
    assert obs['png_sha256']==png
    res[str(w)]=obs
authored=(
'<!doctype html><style>body{margin:0}.btn.disabled,.btn:disabled,fieldset:disabled .btn{pointer-events:none;opacity:.65}</style>'
'<button id="plain" class="btn"></button><button id="direct" class="btn" disabled></button>'
'<div id="classed" class="btn disabled"></div>'
'<fieldset disabled><legend><button id="legend" class="btn"></button></legend>'
'<button id="inherited" class="btn"></button><div id="noncontrol" class="btn"></div></fieldset>')
from playwright.sync_api import sync_playwright
with sync_playwright() as play:
    br=play.chromium.launch(executable_path=str(chrome),chromium_sandbox=True)
    ctx=br.new_context(offline=True,java_script_enabled=False,service_workers='block',viewport={'width':320,'height':120})
    pg=ctx.new_page(); pg.set_content(authored)
    positive=pg.evaluate(js,selector)
    br.close()
by_id={r['id']:r for r in positive['controls']}
# Native :disabled excludes first legend content but the authored descendant
# arm applies there anyway. Non-form descendants can likewise match it.
assert not by_id['legend']['nativeDisabled'] and by_id['legend']['pointer']=='none'
assert not by_id['noncontrol']['nativeDisabled'] and by_id['noncontrol']['pointer']=='none'
assert by_id['inherited']['nativeDisabled'] and not by_id['inherited']['selfDisabled']
print(json.dumps(dict(schema=1,url=pair.ORIGIN+pair.DOC,rule_offset=start,rule_sha256=pair.sha(rule),
    rule=rule.decode(), measurements=res,authored_control=positive),indent=2))
