#!/usr/bin/env python3
"""Exact archived at-rule 40 property witness in pinned Chromium."""
import argparse, importlib.util, json
from pathlib import Path
from urllib.parse import urlsplit
p=argparse.ArgumentParser(description=__doc__)
for name in ('original','css-index','css-assets','pair','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
s=importlib.util.spec_from_file_location('pair',a.pair);pair=importlib.util.module_from_spec(s);s.loader.exec_module(pair)
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
pair.ORIGIN='https://www.mozilla.org';pair.DOC='/en-US/'
root=a.original.read_bytes(); assert pair.sha(root)=='b890ae4c09e3bd5d5b842d2b1008a34f3ada01c6be89663d78b46510f52d7716'
row=next(r for r in json.loads(a.css_index.read_bytes())['rows'] if r['final_url']==pair.ORIGIN+pair.DOC)
routes={pair.DOC:root}
for r in row['ordered_stylesheet_occurrences']:
    pin=r['known_pin'];path=urlsplit(r['url']).path
    body=(a.css_assets/('asset-'+pin['sha256'])).read_bytes()
    assert pair.sha(body)==pin['sha256'] and len(body)==pin['bytes']
    routes[path]=body
pair.ASSETS={path:(Path(path).name,'text/html' if path==pair.DOC else 'text/css',pair.sha(body)) for path,body in routes.items()}
rule=b'embed,img,object,video{-ms-interpolation-mode:bicubic;height:auto;max-width:100%}'
css=routes['/media/css/protocol-mozilla.eafbcba9bb2a.css'];assert css.count(rule)==1 and css.index(rule)==8654
_,result=pair.chromium(a.chromium.resolve(),routes,lambda page:page.evaluate("""() => {
  const sheet=[...document.styleSheets].find(s=>s.href.includes('/protocol-mozilla.'));
  const rule=[...sheet.cssRules].find(r=>r.selectorText==='embed, img, object, video');
  return {propertySupported:CSS.supports('-ms-interpolation-mode','bicubic'),
          standardSupported:CSS.supports('image-rendering','pixelated'),
          parsed:[...rule.style].map(k=>[k,rule.style.getPropertyValue(k)]),
          matches:[...document.querySelectorAll('embed,img,object,video')].reduce((acc,e)=>(acc[e.localName]=(acc[e.localName]||0)+1,acc),{}) };
}"""))
r=result['observations']
assert not r['propertySupported'] and r['standardSupported']
assert r['parsed']==[['height','auto'],['max-width','100%']] and r['matches']['img']>0
print(json.dumps(dict(schema=1,url=pair.ORIGIN+pair.DOC,raw_byte=css.index(rule),raw_rule_sha256=pair.sha(rule),
    scope='Archived offline Chromium CSSOM. The exact obsolete property is unregistered; remaining declarations still match actual elements.', reference=result),indent=2))
