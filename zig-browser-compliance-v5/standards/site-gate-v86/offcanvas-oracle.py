#!/usr/bin/env python3
"""Measure the actual archived responsive panel with offline stock Chromium."""
import argparse
import importlib.util
import json
from pathlib import Path

p = argparse.ArgumentParser(description=__doc__)
for name in ('archive', 'dashboard-tool', 'chromium'):
    p.add_argument('--' + name, type=Path, required=True)
a = p.parse_args()
spec = importlib.util.spec_from_file_location('pair', a.dashboard_tool.resolve(strict=True))
pair = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
pins = {route: (a.archive / value[0]).read_bytes() for route, value in pair.ASSETS.items()}
assert all(pair.sha(pins[route]) == value[2] for route, value in pair.ASSETS.items())
chrome = a.chromium.resolve(strict=True)
assert pair.sha(chrome.read_bytes()) == pair.CHROMIUM_SHA
raw = pins['/docs/5.3/dist/css/bootstrap.min.css']
needle = b'@media (max-width:767.98px){.offcanvas-md{position:fixed;bottom:0;'
assert raw.count(needle) == 1
sample = """() => {
    const e = document.querySelector('#sidebarMenu');
    const content = e.querySelector('.offcanvas-body');
    const box = o => {
       const r = o.getBoundingClientRect();
       return [r.x, r.y, r.width, r.height].map(x => Math.round(64*x));
    };
    const s = getComputedStyle(e), b = getComputedStyle(content);
    const x = innerWidth - 10, y = 85;
    return { viewport:[innerWidth,innerHeight], rect_px64:box(e), body_rect_px64:box(content),
       scrollY, position:s.position, visibility:s.visibility, display:s.display,
       transform:s.transform, zIndex:s.zIndex, transition:s.transition,
       panelFlow:s.flexDirection, maxWidth:s.maxWidth, bottom:s.bottom, right:s.right,
       overflowY:b.overflowY, hiddenHeader:getComputedStyle(e.querySelector('.offcanvas-header')).display === 'none',
       hitPoint:[x,y], panelHit:e.contains(document.elementFromPoint(x,y)),
       headerRectPx64:box(document.querySelector('header.navbar')),
       mainRectPx64:box(document.querySelector('main')) };
}"""
def observe(page):
    first = pair.sha(page.screenshot(animations='disabled'))
    closed = page.evaluate(sample)
    # Only the diagnostic observer adds CSS state. No archived script or click handlers run.
    page.evaluate("() => document.querySelector('#sidebarMenu').classList.add('show')")
    shown_pixels = pair.sha(page.screenshot(animations='disabled'))
    shown = page.evaluate(sample)
    page.evaluate("() => document.querySelector('#sidebarMenu').classList.remove('show')")
    restored = pair.sha(page.screenshot(animations='disabled'))
    assert first == restored
    return dict(stock_png_sha256=first, show_diagnostic_png_sha256=shown_pixels,
                restored_png_sha256=restored, closed=closed, shown=shown)
profiles = {}
for width in (320,390,767,768,1280):
    pair.VIEW = (width,800)
    _, data = pair.chromium(chrome,pins,observe)
    digest = {390:'28f500bf3d3329ebebc50c50b5fee35f8720222f056fc7be581145c0a24812f3',
              1280:pair.BASELINE_REFERENCE_SHA}.get(width)
    observations = data['observations']
    if digest:
        assert data['png_sha256'] == observations['stock_png_sha256'] == digest
    closed, shown = observations['closed'],observations['shown']
    if width < 768:
        assert closed['position'] == shown['position'] == 'fixed'
        assert closed['visibility'] == 'hidden' and shown['visibility'] == 'visible'
        assert closed['rect_px64'][0] == width * 64
        assert shown['rect_px64'][2] == min(400,width) * 64
        assert shown['rect_px64'][0] == max(0,width-400) * 64
        assert not closed['panelHit'] and shown['panelHit']
        assert closed['mainRectPx64'] == shown['mainRectPx64']
    else:
        assert closed['position'] != 'fixed' and closed == shown
        assert observations['stock_png_sha256'] == observations['show_diagnostic_png_sha256']
    profiles[str(width)] = data
print(json.dumps(dict(schema=1,url=pair.ORIGIN+pair.DOC,
      scope='Unchanged pinned offline script-disabled page. Observer adds and removes a CSS class for a diagnostic state only. No native or WPT result.',
      raw_rule_offset=raw.index(needle),profiles=profiles),indent=2))
