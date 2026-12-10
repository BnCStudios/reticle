#!/usr/bin/env python3
"""Measure the exact archived CSS local face availability in pinned stock Chromium."""
import argparse, importlib.util, json
from pathlib import Path
from urllib.parse import urlsplit
p=argparse.ArgumentParser(description=__doc__)
for name in ('original','css-index','css-assets','pair','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
s=importlib.util.spec_from_file_location('pair',a.pair)
pair=importlib.util.module_from_spec(s);s.loader.exec_module(pair)
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
pair.ORIGIN='https://www.mozilla.org';pair.DOC='/en-US/'
root=a.original.read_bytes()
assert pair.sha(root)=='b890ae4c09e3bd5d5b842d2b1008a34f3ada01c6be89663d78b46510f52d7716'
row=next(r for r in json.loads(a.css_index.read_bytes())['rows'] if r['final_url']==pair.ORIGIN+pair.DOC)
routes={pair.DOC:root}
for r in row['ordered_stylesheet_occurrences']:
    pin=r['known_pin']; body=(a.css_assets/('asset-'+pin['sha256'])).read_bytes()
    assert pair.sha(body)==pin['sha256'] and len(body)==pin['bytes']
    routes[urlsplit(r['url']).path]=body
pair.ASSETS={path:(Path(path).name,'text/html' if path==pair.DOC else 'text/css',pair.sha(body)) for path,body in routes.items()}
def observe(page):
    return page.evaluate('''async () => {
      const scoped = [...document.fonts].filter(f=>["headline-fallback","text-fallback"].includes(f.family));
      return await Promise.all(scoped.map(async f => {
        const before=f.status; let loaded=false; let error=null;
        try { await f.load(); loaded=true } catch(e) { error=e.name }
        return {family:f.family,before,after:f.status,loaded,error,ascent:f.ascentOverride,descent:f.descentOverride,
                 lineGap:f.lineGapOverride,size:f.sizeAdjust};
      }));
    }''')
_,data=pair.chromium(a.chromium.resolve(),routes,observe)
rows=data['observations']
assert sorted(r['family'] for r in rows)==['headline-fallback','text-fallback']
assert all(not r['loaded'] and r['after']=='error' for r in rows)
print(json.dumps(dict(schema=1,url=pair.ORIGIN+pair.DOC,scope='Offline exact archived stylesheet definitions in one pinned Linux Chromium environment. Does not authorize dropping local faces generally or claim native equality.',reference=data),indent=2))
