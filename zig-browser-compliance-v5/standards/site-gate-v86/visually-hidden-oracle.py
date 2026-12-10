#!/usr/bin/env python3
"""Inspect actual Dashboard visually-hidden utilities; observe focus diagnostics in loopback-free headless Chromium."""
import argparse
import importlib.util
import json
from pathlib import Path
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser(description=__doc__)
for name in ('archive','dashboard-tool','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
pins={route:(a.archive/v[0]).read_bytes() for route,v in pair.ASSETS.items()}
assert all(pair.sha(pins[route])==v[2] for route,v in pair.ASSETS.items())
chrome=a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes())==pair.CHROMIUM_SHA
raw=pins['/docs/5.3/dist/css/bootstrap.min.css']
start=raw.index(b'.visually-hidden,.visually-hidden-focusable')
end=raw.index(b'.stretched-link::after',start)
rules=raw[start:end].decode()
assert len(rules.split('}'))==4
shape="""target=>{
    const e=document.querySelector(target),p=e.parentElement,s=getComputedStyle(e);
    const rect=r=>[r.x,r.y,r.width,r.height].map(x=>Math.round(64*x));
    const b=e.getBoundingClientRect();
    const px=Math.max(0,Math.min(innerWidth-1,Math.floor(b.x)));
    const py=Math.max(0,Math.min(innerHeight-1,Math.floor(b.y)));
    return {rectPx64:rect(b),parentRectPx64:rect(p.getBoundingClientRect()),
        position:s.position,clip:s.clip,overflow:s.overflow,whiteSpace:s.whiteSpace,display:s.display,
        focus:e.matches(':focus'),focusWithin:e.matches(':focus-within'),
        visible:s.visibility, hit:e.contains(document.elementFromPoint(px,py))};
}"""
def observe(page):
    label=page.evaluate("""() => {
        const e=document.querySelector('#bd-theme-text'), p=e.closest('button');
        return {text:e.textContent.trim(),ariaLabel:p.getAttribute('aria-label'),tag:p.localName,focusableCount:document.querySelectorAll('.visually-hidden-focusable').length,alwaysHiddenCount:document.querySelectorAll('.visually-hidden').length};
    }""")
    assert label==dict(text='Toggle theme',ariaLabel='Toggle theme (auto)',tag='button',focusableCount=0,alwaysHiddenCount=1)
    assert 'button "Toggle theme (auto)"' in page.locator('#bd-theme').aria_snapshot()
    page.evaluate("() => document.querySelector('#bd-theme').removeAttribute('aria-label')")
    assert 'button "Toggle theme"' in page.locator('#bd-theme').aria_snapshot()
    page.evaluate("() => document.querySelector('#bd-theme').setAttribute('aria-label','Toggle theme (auto)')")
    old=page.evaluate(shape,'#bd-theme-text')
    assert old['position']=='absolute' and old['clip']=='rect(0px, 0px, 0px, 0px)'
    assert old['rectPx64'][2:]==[64,64] and not old['hit'] and old['visible']=='visible'
    original=pair.sha(page.screenshot())
    page.evaluate("() => document.querySelector('#bd-theme-text').classList.remove('visually-hidden')")
    unhidden=page.evaluate(shape,'#bd-theme-text')
    changed=pair.sha(page.screenshot())
    page.evaluate("() => document.querySelector('#bd-theme-text').classList.add('visually-hidden')")
    assert original==pair.sha(page.screenshot()) and old==page.evaluate(shape,'#bd-theme-text')
    assert changed != original and unhidden['rectPx64'][2]>64 and unhidden['clip']=='auto'
    return dict(label=label,original=old,revealed_diagnostic=unhidden,revealed_png_sha256=changed)

_, archival=pair.chromium(chrome,pins,observe)
assert archival['png_sha256']==pair.BASELINE_REFERENCE_SHA
with sync_playwright() as p:
    browser=p.chromium.launch(executable_path=str(chrome),headless=True,
                              chromium_sandbox=True,args=['--disable-background-networking'])
    ctx=browser.new_context(offline=True,java_script_enabled=False,service_workers='block',
                            viewport={'width':400,'height':160},device_scale_factor=1)
    page=ctx.new_page()
    page.set_content('<!doctype html><meta charset=utf-8><style>'+rules+'</style>'
        '<button id=first>First</button><button id=single class=visually-hidden-focusable>Single</button>'
        '<div id=group class=visually-hidden-focusable><button id=child>Child</button></div>'
        '<button id=last>Last</button>')
    samples=[]
    for i in range(5):
        if i:
            page.keyboard.press('Tab')
        samples.append(dict(active=page.evaluate('() => document.activeElement.id'),
                            single=page.evaluate(shape,'#single'),group=page.evaluate(shape,'#group')))
    browser.close()
assert [x['active'] for x in samples]==['','first','single','child','last']
assert [x['single']['position'] for x in samples]==['absolute','absolute','static','absolute','absolute']
assert [x['group']['position'] for x in samples]==['absolute','absolute','absolute','static','absolute']
assert [x['single']['focus'] for x in samples]==[False,False,True,False,False]
assert [x['group']['focusWithin'] for x in samples]==[False,False,False,True,False]
print(json.dumps(dict(schema=1,url=pair.ORIGIN+pair.DOC,
    scope='Pinned Chromium stock Dashboard scripts off and a separate authored keyboard fixture with exact archived utility CSS. No native claim.',
    utility_raw_byte_offset=start,rule_group_sha256=pair.sha(rules.encode()),archival=archival,keyboard_fixture=samples),indent=2))
