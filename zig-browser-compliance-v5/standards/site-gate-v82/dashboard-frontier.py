#!/usr/bin/env python3
"""Chromium observation of the exact next Dashboard selector, using no page JS."""
from collections import Counter
import argparse
import importlib.util
import json
from io import BytesIO
from PIL import Image
from pathlib import Path

spec = importlib.util.spec_from_file_location('dashboard_pair', Path(__file__).with_name('dashboard-pair.py'))
pair = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
p = argparse.ArgumentParser()
p.add_argument('--archive',type=Path,required=True)
p.add_argument('--chromium',type=Path,required=True)
a=p.parse_args()
pins={path:(a.archive/asset[0]).read_bytes() for path,asset in pair.ASSETS.items()}
assert all(pair.sha(pins[path])==asset[2] for path,asset in pair.ASSETS.items())
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
selector='.table>:not(caption)>*>*'
js = """selector => {
  const matches = [...document.querySelectorAll(selector)];
  const computed = el => {
    const s = getComputedStyle(el);
    return {tag:el.localName, boxShadow:s.boxShadow, padding:s.padding, 
      backgroundColor:s.backgroundColor,color:s.color,borderBottomWidth:s.borderBottomWidth,
      tableAccent:s.getPropertyValue('--bs-table-accent-bg').trim(),
      shadowState:s.getPropertyValue('--bs-table-bg-state').trim(),
      shadowType:s.getPropertyValue('--bs-table-bg-type').trim()};
  };
  const sample = alpha => {
    const el = matches.find(el => {
      const r=el.getBoundingClientRect();
      return el.localName==='td' && getComputedStyle(el).boxShadow.includes(alpha) &&
        r.right >= 8 && r.right <= innerWidth && r.top >= 0 && r.bottom <= innerHeight;
    });
    if (!el) return null;
    const r=el.getBoundingClientRect();
    return {xy:[Math.floor(r.right)-7, Math.floor((r.top+r.bottom)*.5)],
      bounds:[r.left,r.top,r.right,r.bottom]};
  };
  return {viewport:[innerWidth,innerHeight], tags:[...new Set(matches.map(e => e.localName))],
    matchCount:matches.length, styles:matches.map(computed),
    points:{striped:sample('0.05)'),unstriped:sample('0)')}};
}"""
reference,r=pair.chromium(a.chromium.resolve(),pins,lambda page: page.evaluate(js,selector))
obs=r['observations']
with Image.open(BytesIO(reference)) as bitmap:
    bitmap=bitmap.convert('RGB')
    for sample in obs['points'].values():
        if sample: sample['rgb']=bitmap.getpixel(tuple(sample['xy']))
rule=(b'.table>:not(caption)>*>*{padding:.5rem .5rem;color:var(--bs-table-color-state,'
      b'var(--bs-table-color-type,var(--bs-table-color)));background-color:var(--bs-table-bg);'
      b'border-bottom-width:var(--bs-border-width);box-shadow:inset 0 0 0 9999px '
      b'var(--bs-table-bg-state,var(--bs-table-bg-type,var(--bs-table-accent-bg)))}')
sheet = pins['/docs/5.3/dist/css/bootstrap.min.css']
assert sheet.count(rule) == 1
r['archived_stylesheet_rule_byte']=sheet.index(rule)
r['archived_rule_sha256']=pair.sha(rule)
r['box_shadow_declaration']=rule.decode().split('box-shadow:',1)[1].removesuffix('}')
styles=Counter(json.dumps(style,sort_keys=True) for style in obs.pop('styles'))
obs['countsByComputedStyle']=[dict(count=count,style=json.loads(style)) for style,count in sorted(styles.items())]
r['selector']=selector
r['assets']={pair.ORIGIN+path:pair.sha(raw) for path,raw in pins.items()}
assert r['png_sha256']==pair.BASELINE_REFERENCE_SHA
print(json.dumps(r,indent=2))
